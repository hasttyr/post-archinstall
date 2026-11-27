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
  assert_eq "base snapshots gpu laptop desktop theme shell gaming dev" "$MODULES"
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
  unset GPU MODULES; source "$f"; assert_eq "amd" "$GPU"; assert_eq "base dev" "$MODULES"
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
