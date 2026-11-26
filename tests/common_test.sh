test_pkg_install_skips_installed() {
  DRY_RUN=1; PACMAN_INSTALLED_CMD="printf 'git\n'"
  out=$(pkg_install git jq 2>/dev/null)
  assert_contains "$out" "DRY: sudo pacman -S --needed --noconfirm jq"
  assert_not_contains "$out" " git"
}
test_pkg_install_all_installed_noop() {
  DRY_RUN=1; PACMAN_INSTALLED_CMD="printf 'git\njq\n'"
  assert_eq "" "$(pkg_install git jq 2>/dev/null)"
}
test_aur_install_uses_yay() {
  DRY_RUN=1; PACMAN_INSTALLED_CMD="printf 'git\n'"
  assert_eq "DRY: yay -S --needed --noconfirm foo" "$(aur_install git foo 2>/dev/null)"
}
test_run_dry_does_not_execute() {
  d=$(mktemp -d); DRY_RUN=1
  assert_eq "DRY: touch $d/x" "$(run touch "$d/x" 2>/dev/null)"
  [[ ! -e "$d/x" ]] || fail "dry run executed command"
}
test_run_executes() {
  d=$(mktemp -d); DRY_RUN=0
  run touch "$d/x" 2>/dev/null
  [[ -e "$d/x" ]] || fail "command not executed"
}
test_log_appends_to_log_file() {
  LOG_FILE=$(mktemp); log "hello" 2>/dev/null
  assert_contains "$(cat "$LOG_FILE")" "hello"
}
test_die_exits_1() {
  ( die "boom" ) 2>/dev/null && fail "die returned 0"
  assert_eq "1" "$( ( die boom ) >/dev/null 2>&1; echo $? )"
}
test_notes_collected_and_printed() {
  note "first"; note "second"
  out=$(print_notes)
  assert_contains "$out" "first"; assert_contains "$out" "second"
}
test_ensure_line_idempotent() {
  f=$(mktemp); ensure_line "$f" "a=1"; ensure_line "$f" "a=1"
  assert_eq "1" "$(grep -c '^a=1$' "$f")"
}
test_ensure_line_dry_run_untouched() {
  f=$(mktemp); DRY_RUN=1
  assert_eq "DRY: write $f" "$(ensure_line "$f" "a=1")"
  assert_eq "0" "$(wc -c < "$f")"
}
test_write_block_preserves_outside() {
  f=$(mktemp); printf 'alias x=y\n' > "$f"
  write_block "$f" "one"; write_block "$f" "two"
  assert_eq "1" "$(grep -c '>>> arch-postinstall >>>' "$f")"
  assert_contains "$(cat "$f")" "alias x=y"
  assert_contains "$(cat "$f")" "two"; assert_not_contains "$(cat "$f")" "one"
  assert_eq "alias x=y" "$(cat "$f.bak")"
}
test_write_block_named_blocks_coexist() {
  f=$(mktemp)
  write_block "$f" "a/&b" alpha; write_block "$f" "two" beta; write_block "$f" "a2" alpha
  c=$(cat "$f")
  assert_eq "1" "$(grep -c '>>> arch-postinstall:alpha >>>' "$f")"
  assert_eq "1" "$(grep -c '<<< arch-postinstall:beta <<<' "$f")"
  assert_contains "$c" "a2"; assert_contains "$c" "two"
  assert_not_contains "$c" "a/&b"
}
test_write_block_dry_run_untouched() {
  f=$(mktemp); DRY_RUN=1
  assert_eq "DRY: write $f" "$(write_block "$f" "x")"
  assert_eq "0" "$(wc -c < "$f")"
}
test_write_file_unchanged_no_bak_churn() {
  d=$(mktemp -d); write_file "$d/c" "x"; write_file "$d/c" "x"
  assert_eq "x" "$(cat "$d/c")"; [[ ! -e "$d/c.bak" ]] || fail "bak on new file"
}
test_write_file_backs_up_once() {
  d=$(mktemp -d); printf 'orig\n' > "$d/c"
  write_file "$d/c" "v1"; write_file "$d/c" "v2"
  assert_eq "v2" "$(cat "$d/c")"; assert_eq "orig" "$(cat "$d/c.bak")"
}
test_write_file_dry_run_untouched() {
  d=$(mktemp -d); DRY_RUN=1
  assert_eq "DRY: write $d/c" "$(write_file "$d/c" "x")"
  [[ ! -e "$d/c" ]] || fail "dry run wrote file"
}
test_write_block_replaces_in_place() {
  f=$(mktemp); printf 'top\n' > "$f"
  write_block "$f" "one"; printf 'after\n' >> "$f"
  write_block "$f" "two"
  assert_eq $'top\n# >>> arch-postinstall >>>\ntwo\n# <<< arch-postinstall <<<\nafter' "$(cat "$f")"
}
test_write_block_unterminated_marker_refuses() {
  f=$(mktemp); printf 'a\n# >>> arch-postinstall >>>\nb\nc\n' > "$f"; before=$(cat "$f")
  write_block "$f" "x" 2>/dev/null && fail "returned 0"
  assert_eq "$before" "$(cat "$f")"
  [[ ! -e "$f.bak" ]] || fail "bak created"
}
test_unreadable_file_untouched() {
  [[ $EUID -ne 0 ]] || return 0
  f=$(mktemp); printf 'secret\n' > "$f"; chmod 000 "$f"
  ensure_line "$f" "a=1" 2>/dev/null && fail "ensure_line returned 0"
  write_block "$f" "x" 2>/dev/null && fail "write_block returned 0"
  write_file "$f" "x" 2>/dev/null && fail "write_file returned 0"
  chmod 600 "$f"; assert_eq "secret" "$(cat "$f")"
}
test_enable_service_no_start() {
  DRY_RUN=1; SUDO=sudo; systemctl() { return 1; }
  out=$(enable_service foo.service --no-start 2>/dev/null)
  assert_eq "DRY: sudo systemctl enable foo.service" "$out"
  out=$(enable_service foo.service 2>/dev/null)
  assert_eq "DRY: sudo systemctl enable --now foo.service" "$out"
  systemctl() { return 0; }
  assert_eq "" "$(enable_service foo.service --no-start 2>/dev/null)"
}
test_run_failure_records_command() {
  DRY_RUN=0; LOG_FILE=$(mktemp); FAILED_CMD=""
  run false 2> /dev/null; rc=$?
  assert_eq 1 "$rc"
  assert_eq "false" "$FAILED_CMD"
  assert_contains "$(cat "$LOG_FILE")" "Falló: false"
}
test_store_failure_records_command() {
  DRY_RUN=0; FAILED_CMD=""; d=$(mktemp -d)
  write_file "$d/missing/dir/f" "x" 2> /dev/null && fail "expected failure"
  assert_contains "$FAILED_CMD" "write $d/missing/dir/f"
}
test_aur_install_without_yay_fails() {
  DRY_RUN=0; PACMAN_INSTALLED_CMD="printf ''"; FAILED_CMD=""
  _has_yay() { return 1; }
  yay() { echo "YAY CALLED"; }
  out=$(aur_install foo 2>&1) && fail "expected failure"
  assert_contains "$out" "yay no está instalado: ejecuta primero el módulo base"
  assert_not_contains "$out" "YAY CALLED"
  DRY_RUN=1
  assert_eq "DRY: yay -S --needed --noconfirm foo" "$(aur_install foo 2> /dev/null)"
}
test_kernel_headers() {
  PACMAN_INSTALLED_CMD="printf ''"; KERNELS="linux-zen"; MODULES="gpu"
  assert_eq "linux-zen-headers" "$(kernel_headers)"
  MODULES="base gpu"
  assert_eq "linux-zen-headers linux-lts-headers" "$(kernel_headers)"
  MODULES="gpu"; PACMAN_INSTALLED_CMD="echo linux-lts"
  assert_eq "linux-zen-headers linux-lts-headers" "$(kernel_headers)"
  KERNELS="linux-zen linux-lts"
  assert_eq "linux-zen-headers linux-lts-headers" "$(kernel_headers)"
}
test_soft_run_keeps_failed_cmd() {
  DRY_RUN=0; FAILED_CMD="prev"; out=$(soft_run false 2>&1; echo "rc=$? f=$FAILED_CMD")
  assert_contains "$out" "rc=0 f=prev"; assert_contains "$out" "WARN"
}
test_accent_value() {
  ACCENT=green; assert_eq green "$(accent_value)"
  unset ACCENT; assert_eq blue "$(accent_value)"
  ACCENT=teal; assert_eq blue "$(accent_value 2> /dev/null)"
  ACCENT=slate; assert_eq grey "$(accent_icon)"
  ACCENT=blue; assert_eq blue "$(accent_icon)"
}
