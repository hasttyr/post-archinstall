# shellcheck disable=SC1091
source lib/detect.sh
source modules/dev.sh

_dev_setup() {
  DRY_RUN=1; PACMAN_INSTALLED_CMD="printf ''"; SUDO=sudo
  ROOT=$(mktemp -d); HOME=$(mktemp -d); NOTES=()
  FS=btrfs
  systemctl() { return 1; }
  sudo() { "$@"; }
  id() { echo "users wheel"; }
  _fnm_has_lts() { return 1; }
  _is_subvolume() { return 1; }
  _has_yay() { return 0; }
  _git_get() { return 1; }
  _gh_logged_in() { return 1; }
  _vscode_installed_exts() { :; }
  CLAUDE_SETUP_DIR=/nonexistent
}
_dev_run() { "$1" > "$ROOT/out" 2>&1; out=$(cat "$ROOT/out"); }

test_vscode_font_new_file() {
  d=$(mktemp -d); DRY_RUN=0; set_vscode_font "$d/s.json" 2> /dev/null
  assert_eq "'JetBrainsMono Nerd Font Mono'" "$(jq -r '.["editor.fontFamily"]' "$d/s.json")"
  assert_eq "'JetBrainsMono Nerd Font Mono'" "$(jq -r '.["terminal.integrated.fontFamily"]' "$d/s.json")"
}
test_vscode_font_creates_dir() {
  d=$(mktemp -d); DRY_RUN=0; set_vscode_font "$d/a/b/s.json" 2> /dev/null
  [[ -f "$d/a/b/s.json" ]] || fail "not created"
}
test_vscode_font_keeps_user_value() {
  d=$(mktemp -d); echo '{"editor.fontFamily":"Fira"}' > "$d/s.json"; DRY_RUN=0
  set_vscode_font "$d/s.json" 2> /dev/null
  assert_eq "Fira" "$(jq -r '.["editor.fontFamily"]' "$d/s.json")"
  assert_eq "'JetBrainsMono Nerd Font Mono'" "$(jq -r '.["terminal.integrated.fontFamily"]' "$d/s.json")"
  [[ -f "$d/s.json.bak" ]] || fail "no .bak"
}
test_vscode_font_jsonc_untouched() {
  d=$(mktemp -d); printf '{\n // c\n "a":1\n}\n' > "$d/s.json"; before=$(cat "$d/s.json"); DRY_RUN=0
  set_vscode_font "$d/s.json" 2> /dev/null
  assert_eq "$before" "$(cat "$d/s.json")"
}
test_vscode_font_dry_run() {
  d=$(mktemp -d); DRY_RUN=1; out=$(set_vscode_font "$d/n/s.json" 2> /dev/null)
  assert_eq "DRY: write $d/n/s.json" "$out"
  [[ ! -e "$d/n" ]] || fail "touched fs"
}
test_dev_docker_subvolume_missing() {
  _dev_setup; _dev_run module_dev
  assert_contains "$out" "btrfs subvolume create $ROOT/var/lib/docker"
}
test_dev_docker_subvolume_existing() {
  _dev_setup; mkdir -p "$ROOT/var/lib/docker"; _dev_run module_dev
  assert_not_contains "$out" "subvolume"
  assert_contains "${NOTES[*]}" "snapshots"
}
test_dev_docker_subvolume_not_btrfs() {
  _dev_setup; FS=ext4; _dev_run module_dev
  assert_not_contains "$out" "subvolume"
}
test_dev_packages_and_config() {
  _dev_setup; _dev_run module_dev
  assert_contains "$out" "docker docker-compose docker-buildx git github-cli ripgrep jq fd fzf bat eza fnm uv"
  assert_contains "$out" "DRY: write $ROOT/etc/docker/daemon.json"
  assert_contains "$out" "DRY: write $ROOT/etc/sysctl.d/80-dev.conf"
  assert_contains "$out" "systemctl enable --now docker.socket"
  assert_contains "$out" "usermod -aG docker"
  assert_contains "$out" "yay -S --needed --noconfirm visual-studio-code-bin"
  assert_contains "$out" "DRY: write $HOME/.zshrc"
  assert_contains "${NOTES[*]}" "grupo docker equivale a root"
}
test_dev_daemon_json_kept() {
  _dev_setup; mkdir -p "$ROOT/etc/docker"; echo '{}' > "$ROOT/etc/docker/daemon.json"; _dev_run module_dev
  assert_not_contains "$out" "daemon.json"
}
test_dev_fnm() {
  _dev_setup; _dev_run module_dev
  assert_contains "$out" "DRY: fnm install --lts"
  assert_contains "$out" "DRY: fnm default lts-latest"
  _fnm_has_lts() { return 0; }; _dev_run module_dev
  assert_not_contains "$out" "fnm install"
}
test_dev_zshrc_block() {
  _dev_setup; DRY_RUN=0; _fnm_has_lts() { return 0; }
  _dev_fnm_shell
  grep -qxF '# >>> arch-postinstall:dev >>>' "$HOME/.zshrc" || fail "no marker"
  grep -qF 'fnm env --use-on-cd --shell zsh' "$HOME/.zshrc" || fail "no fnm line"
}
test_dev_no_php() {
  _dev_setup; _dev_run module_dev
  assert_not_contains "$out" " php"; assert_not_contains "$out" "composer"
}
test_dev_docker_already_subvolume_no_note() {
  _dev_setup; mkdir -p "$ROOT/var/lib/docker"; _is_subvolume() { return 0; }; _dev_run module_dev
  assert_not_contains "$out" "subvolume create"
  assert_not_contains "${NOTES[*]}" "directorio normal"
}
test_dev_docker_prep_failure_stops() {
  _dev_setup; DRY_RUN=0; : > "$ROOT/calls"
  run() { echo "$*" >> "$ROOT/calls"; [[ "$*" != *"subvolume create"* ]]; }
  pkg_install() { echo "pkg $*" >> "$ROOT/calls"; }
  module_dev > /dev/null 2>&1 && fail "expected non-zero return"
  assert_not_contains "$(cat "$ROOT/calls")" "pkg docker"
}
test_dev_vscode_oss_kept() {
  _dev_setup; PACMAN_INSTALLED_CMD="printf 'code\n'"; _dev_run module_dev
  assert_not_contains "$out" "visual-studio-code-bin"
  assert_contains "$out" "DRY: write $HOME/.config/Code - OSS/User/settings.json"
}
test_dev_git_defaults() {
  _dev_setup; _dev_run module_dev
  assert_contains "$out" "DRY: git config --global init.defaultBranch main"
  assert_contains "$out" "DRY: git config --global core.editor code --wait"
  assert_contains "$out" "dry-run: se pediría user.email"
  assert_contains "${NOTES[*]}" "gh auth login"
}
test_dev_git_keeps_existing() {
  _dev_setup; _git_get() { echo x; }; _gh_logged_in() { return 0; }; _dev_run module_dev
  assert_not_contains "$out" "git config"
  assert_not_contains "$out" "se pediría"
  assert_not_contains "${NOTES[*]}" "gh auth"
}
test_dev_git_identity_prompted() {
  _dev_setup; DRY_RUN=0; : > "$ROOT/calls"
  git() { echo "git $*" >> "$ROOT/calls"; }
  _git_ask() { [[ "$1" == Nombre* ]] && echo "Ana"; }
  _dev_git > /dev/null 2>&1
  assert_contains "$(cat "$ROOT/calls")" "git config --global user.name Ana"
  assert_not_contains "$(cat "$ROOT/calls")" "user.email"
  assert_contains "${NOTES[*]}" "git config --global user.email"
}
test_dev_vscode_src_prefers_claude_setup() {
  _dev_setup; CLAUDE_SETUP_DIR=$(mktemp -d); mkdir -p "$CLAUDE_SETUP_DIR/config/vscode"
  touch "$CLAUDE_SETUP_DIR/config/vscode/"{extensions.txt,settings.json}
  assert_eq "$CLAUDE_SETUP_DIR/config/vscode" "$(_vscode_src)"
  CLAUDE_SETUP_DIR=/nonexistent; assert_contains "$(_vscode_src)" "files/vscode"
}
test_dev_vscode_extensions() {
  _dev_setup; src=$(mktemp -d); CLAUDE_SETUP_DIR=$src; mkdir -p "$src/config/vscode"
  printf 'a.one\r\n\n# c\nB.Two\n' > "$src/config/vscode/extensions.txt"; echo '{}' > "$src/config/vscode/settings.json"
  _vscode_installed_exts() { echo b.two; }
  _dev_run module_dev
  assert_contains "$out" "DRY: code --install-extension a.one"
  assert_not_contains "$out" $'a.one\r'
  assert_not_contains "$out" "install-extension B.Two"; assert_not_contains "$out" "# c"
}
test_dev_vscode_settings_copied_only_when_absent() {
  _dev_setup; DRY_RUN=0; src=$(mktemp -d)/config/vscode; mkdir -p "$src"; CLAUDE_SETUP_DIR=${src%/config/vscode}
  : > "$src/extensions.txt"; echo '{"x":1}' > "$src/settings.json"
  code() { :; }; dst="$HOME/c/settings.json"
  _dev_vscode "$dst" > /dev/null 2>&1; assert_eq '{"x":1}' "$(cat "$dst")"
  echo mine > "$dst"; _dev_vscode "$dst" > /dev/null 2>&1; assert_eq mine "$(cat "$dst")"
  assert_contains "${NOTES[*]}" "settings.json"
}
test_dev_vscode_ext_failure_soft() {
  _dev_setup; DRY_RUN=0; src=$(mktemp -d)/config/vscode; mkdir -p "$src"; CLAUDE_SETUP_DIR=${src%/config/vscode}
  echo bad.ext > "$src/extensions.txt"; echo '{}' > "$src/settings.json"; FAILED_CMD=""
  code() { return 1; }
  _dev_vscode "$HOME/s.json" > /dev/null 2>&1 || fail "rc"
  assert_eq "" "$FAILED_CMD"
}
test_vendored_vscode_files_present() {
  [[ -s files/vscode/extensions.txt && -s files/vscode/settings.json ]] || fail missing
}
test_dev_vscode_rerun_quiet() {
  _dev_setup; DRY_RUN=0; src=$(mktemp -d)/config/vscode; mkdir -p "$src"; CLAUDE_SETUP_DIR=${src%/config/vscode}
  : > "$src/extensions.txt"; printf '{\n // c\n "editor.fontFamily": "JetBrainsMono Nerd Font Mono"\n}\n' > "$src/settings.json"
  vs="$HOME/c/settings.json"; mkdir -p "${vs%/*}"; cp "$src/settings.json" "$vs"
  declare -F _dev_vscode_all > /dev/null || fail "no _dev_vscode_all"
  code() { :; }; _dev_run_vscode() { _dev_vscode_all "$vs"; }; _dev_run _dev_run_vscode
  assert_not_contains "$out" "No se pudo editar"
  assert_not_contains "${NOTES[*]}" "compáralo"
}
test_dev_vscode_src_needs_both_files() {
  _dev_setup; CLAUDE_SETUP_DIR=$(mktemp -d); mkdir -p "$CLAUDE_SETUP_DIR/config/vscode"
  touch "$CLAUDE_SETUP_DIR/config/vscode/extensions.txt"
  assert_contains "$(_vscode_src)" "files/vscode"
  touch "$CLAUDE_SETUP_DIR/config/vscode/settings.json"
  assert_eq "$CLAUDE_SETUP_DIR/config/vscode" "$(_vscode_src)"
}
test_dev_vscode_skipped_without_code() {
  _dev_setup; DRY_RUN=0; _has_code() { return 1; }; code() { echo CALLED; }
  out=$(_dev_vscode_all "$HOME/s.json" 2>&1)
  assert_not_contains "$out" "CALLED"; assert_eq 1 "$(grep -c WARN <<< "$out")"
}
test_dev_git_identity_trimmed_and_validated() {
  _dev_setup; DRY_RUN=0; : > "$ROOT/calls"
  git() { echo "git $*" >> "$ROOT/calls"; }
  _git_ask() { [[ "$1" == Nombre* ]] && echo "  Ana Pérez  " || echo "no-es-email"; }
  _dev_git > /dev/null 2>&1
  assert_contains "$(cat "$ROOT/calls")" "user.name Ana Pérez"
  assert_not_contains "$(cat "$ROOT/calls")" "user.name  "
  assert_not_contains "$(cat "$ROOT/calls")" "user.email"
  assert_contains "${NOTES[*]}" "user.email"
}
