#!/usr/bin/env bash
# Tests for install.sh (sourced; main only runs when executed).

test_defaults_desktop_no_laptop_module() {
  source install.sh; detect_laptop() { echo 0; }; detect_fs() { echo ext4; }
  detect_gpu() { echo amd; }
  defaults_from_detection
  assert_not_contains " $MODULES " " laptop "
  assert_not_contains " $MODULES " " snapshots "
  assert_contains " $MODULES " " gpu "
  assert_eq "0" "$PRINTING"
  assert_eq "" "$GAMING_LAUNCHERS"
  assert_eq "1" "$SCX"
}
test_defaults_laptop_btrfs_keeps_all() {
  source install.sh; detect_laptop() { echo 1; }; detect_fs() { echo btrfs; }
  detect_gpu() { echo hybrid-amd-nvidia; }
  defaults_from_detection
  assert_eq "base snapshots gpu laptop desktop theme shell gaming git dev" "$MODULES"
  assert_eq "blue" "$ACCENT"
}
test_defaults_unknown_gpu_drops_gpu_module() {
  source install.sh; detect_laptop() { echo 0; }; detect_fs() { echo btrfs; }
  detect_gpu() { echo unknown; }
  out=$(defaults_from_detection 2>&1)
  assert_contains "$out" "GPU"
  defaults_from_detection 2> /dev/null
  assert_not_contains " $MODULES " " gpu "
}
test_save_conf_roundtrip() {
  source install.sh; GPU=amd MODULES="base dev"; f=$(mktemp); save_conf "$f"
  unset GPU MODULES
  # shellcheck disable=SC1090
  source "$f"; assert_eq "amd" "$GPU"; assert_eq "base dev" "$MODULES"
  assert_contains "$(cat "$f")" 'GPU="amd"'
  rm -f "$f"
}
test_parse_args() {
  source install.sh; parse_args --dry-run --menu --only base,dev
  assert_eq "1" "$DRY_RUN"; assert_eq "1" "$MENU"; assert_eq "base dev" "$ONLY"
}
test_parse_args_rejects_unknown() {
  source install.sh; out=$(parse_args --bogus 2>&1); assert_contains "$out" "--bogus"
}
test_help() {
  out=$(bash install.sh -h 2>&1); assert_contains "$out" "--dry-run"; assert_contains "$out" "--only"
}
test_refuses_root() {
  out=$(PREFLIGHT_UID=0 bash install.sh --dry-run 2>&1); assert_contains "$out" "root"
}
test_run_modules_order_and_filter() {
  source install.sh; MODULES_DIR=$(mktemp -d)
  for m in base dev gpu; do echo "module_$m() { echo ran-$m; }" > "$MODULES_DIR/$m.sh"; done
  out=$(run_modules "dev base" 2> /dev/null)
  assert_eq $'ran-base\nran-dev' "$out"
  rm -rf "$MODULES_DIR"
}
test_run_modules_missing_dies() {
  source install.sh; MODULES_DIR=$(mktemp -d)
  out=$(run_modules "base" 2>&1) && fail "expected failure"
  assert_contains "$out" "Falló el módulo base"
  rm -rf "$MODULES_DIR"
}
test_only_rejects_unknown_module() {
  source install.sh; out=$(parse_args --only base,foo 2>&1) && fail "expected failure"
  assert_contains "$out" "Módulo desconocido: foo"
}
test_run_modules_failed_step_dies_and_stops() {
  source install.sh; MODULES_DIR=$(mktemp -d); DRY_RUN=0
  echo 'module_base() { run false; return 0; }' > "$MODULES_DIR/base.sh"
  echo 'module_dev() { echo ran-dev; }' > "$MODULES_DIR/dev.sh"
  out=$(run_modules "base dev" 2>&1) && fail "expected failure"
  assert_contains "$out" "Falló el módulo base: false"
  assert_not_contains "$out" "ran-dev"
  rm -rf "$MODULES_DIR"
}
test_run_modules_nonzero_return_dies() {
  source install.sh; MODULES_DIR=$(mktemp -d)
  echo 'module_base() { return 3; }' > "$MODULES_DIR/base.sh"
  echo 'module_dev() { echo ran-dev; }' > "$MODULES_DIR/dev.sh"
  out=$(run_modules "base dev" 2>&1) && fail "expected failure"
  assert_contains "$out" "Falló el módulo base"
  assert_not_contains "$out" "ran-dev"
  rm -rf "$MODULES_DIR"
}
test_save_conf_dry_run_writes_nothing() {
  source install.sh; DRY_RUN=1; d=$(mktemp -d)
  out=$(save_conf "$d/hosts/h.conf" 2>&1)
  assert_contains "$out" "DRY: write $d/hosts/h.conf"
  [[ ! -e "$d/hosts" ]] || fail "dry run created hosts dir"
}
test_save_conf_has_accent() {
  source install.sh; ACCENT=pink; f=$(mktemp); save_conf "$f"
  assert_contains "$(cat "$f")" 'ACCENT="pink"'; assert_contains "$(cat "$f")" 'CLAUDE_SETUP_DIR="'; rm -f "$f"
}
test_menu_accent_radiolist() {
  source install.sh; CPU=x GPU=x LAPTOP=0 FS=x BOOTLOADER=x ENCRYPTED=0 KERNELS=x
  MODULES=base PRINTING=0 SCX=0 BRAVE=0 GAMING_LAUNCHERS="" ACCENT=purple
  W=$(mktemp)
  whiptail() {
    case "$2" in
      "Color de acento") echo "$*" > "$W"; echo green >&2 ;;
      Confirmar) echo "$*" >> "$W.c" ;;
      *) echo base >&2 ;;
    esac
  }
  show_menu
  assert_eq green "$ACCENT"
  assert_contains "$(cat "$W")" "--radiolist"
  assert_contains "$(cat "$W")" "purple purple ON"
  assert_contains "$(cat "$W")" "slate slate OFF"
  assert_contains "$(cat "$W.c")" "Acento: green"
}
test_help_lists_theme() { out=$(bash install.sh -h 2>&1); assert_contains "$out" "desktop theme shell"; }
test_accent_normalized_once() {
  source install.sh; ACCENT=teal; out=$(normalize_accent 2>&1; echo "A=$ACCENT")
  assert_contains "$out" "A=blue"; assert_eq 1 "$(grep -c 'no válido' <<< "$out")"
}
test_host_conf_example_keys() {
  source install.sh; f=host.conf.example
  for k in "${CONF_KEYS[@]}"; do grep -q "^$k=" "$f" || fail "missing $k"; done
}
test_modules_discovered_in_order() {
  source install.sh
  assert_eq "base snapshots gpu laptop desktop theme shell gaming git dev lamp" "${ALL_MODULES[*]}"
}
test_module_headers_consistent() {
  source install.sh; local m d
  for m in "${ALL_MODULES[@]}"; do
    [[ -n "$(_meta "$m" menu)" ]] || fail "$m: no @menu"
    for d in $(_meta "$m" deps); do
      [[ " ${ALL_MODULES[*]} " == *" $d "* ]] || fail "$m: unknown dep $d"
      (($(_meta "$d" order) < $(_meta "$m" order))) || fail "$m: dep $d must have a lower @order"
    done
  done
}
_fake_modules() {
  MODULES_DIR=$(mktemp -d); ALL_MODULES=(base git dev); unset -f module_base_done
  printf '# @deps\n' > "$MODULES_DIR/base.sh"
  printf '# @deps\n' > "$MODULES_DIR/git.sh"
  printf '# @deps base\nmodule_dev() { :; }\n' > "$MODULES_DIR/dev.sh"
}
test_resolve_adds_missing_dep_first() {
  source install.sh; _fake_modules
  echo 'module_base_done() { return 1; }' >> "$MODULES_DIR/base.sh"
  out=$(resolve_modules "dev" 2> "$MODULES_DIR/log")
  assert_eq "base dev" "$out"
  assert_contains "$(cat "$MODULES_DIR/log")" "Se añade el módulo base: lo necesita dev"
}
test_resolve_skips_dep_already_done() {
  source install.sh; _fake_modules
  echo 'module_base_done() { return 0; }' >> "$MODULES_DIR/base.sh"
  assert_eq "git dev" "$(resolve_modules "dev git" 2> /dev/null)"
}
test_resolve_dep_without_done_check_always_runs() {
  source install.sh; _fake_modules
  assert_eq "base dev" "$(resolve_modules "dev" 2> /dev/null)"
}
test_base_done_needs_yay_and_multilib() {
  source modules/base.sh; ROOT=$(mktemp -d); mkdir -p "$ROOT/etc"
  printf '[multilib]\nInclude = x\n' > "$ROOT/etc/pacman.conf"
  _has_yay() { return 0; }; module_base_done || fail "should be done"
  _has_yay() { return 1; }; module_base_done && fail "no yay"
  _has_yay() { return 0; }; printf '#[multilib]\n' > "$ROOT/etc/pacman.conf"
  module_base_done && fail "multilib commented"
  return 0
}
test_menu_lists_every_module() {
  source install.sh; CPU=x GPU=x LAPTOP=0 FS=x BOOTLOADER=x ENCRYPTED=0 KERNELS=x
  MODULES=base PRINTING=0 SCX=0 BRAVE=0 GAMING_LAUNCHERS="" ACCENT=blue; W=$(mktemp)
  whiptail() { [[ "$2" == Módulos ]] && echo "$*" > "$W"; [[ "$2" == "Color de acento" ]] && echo blue >&2; echo base >&2; }
  show_menu
  assert_contains "$(cat "$W")" "git Git y GitHub CLI OFF"
  assert_contains "$(cat "$W")" "base Base del sistema ON"
}
