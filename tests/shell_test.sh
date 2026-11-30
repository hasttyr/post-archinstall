# shellcheck disable=SC1091
source lib/detect.sh
source modules/shell.sh

_sh_setup() {
  DRY_RUN=0; PACMAN_INSTALLED_CMD="printf ''"; SUDO=""; NOTES=()
  HOME=$(mktemp -d); CALLS="$HOME/calls"
  pkg_install() { :; }
  chsh() { echo "chsh $*" >> "$CALLS"; }
  gsettings() { echo "gsettings $*" >> "$CALLS"; }
  _login_shell() { echo /usr/bin/bash; }
  _gnome_terminal_profile() { echo "org.gnome.Terminal.Legacy.Profile:/org/gnome/terminal/legacy/profiles:/:abc/"; }
}

test_shell_block_order() { b=$(cat files/zshrc-block.zsh)
  [[ $(grep -n autosuggestions.zsh <<<"$b" | head -1 | cut -d: -f1) -lt $(grep -n syntax-highlighting.zsh <<<"$b" | head -1 | cut -d: -f1) ]] || fail order1
  [[ $(grep -n syntax-highlighting.zsh <<<"$b" | head -1 | cut -d: -f1) -lt $(grep -n history-substring-search.zsh <<<"$b" | head -1 | cut -d: -f1) ]] || fail order2; }
test_shell_block_parses() { zsh -n files/zshrc-block.zsh || fail "zsh syntax"; }
test_fastfetch_guard() { assert_contains "$(cat files/zshrc-block.zsh)" '[[ -o interactive && -z $SSH_CONNECTION && $TERM_PROGRAM != vscode ]] && fastfetch'; }
test_shell_templates_valid() {
  python3 -c 'import tomllib,sys; tomllib.load(open("files/starship.toml","rb"))' || fail toml
  jq -e . <(sed 's|^\s*//.*||' files/fastfetch.jsonc) > /dev/null || fail jsonc
}
test_shell_rerun_one_block() {
  _sh_setup; PACMAN_INSTALLED_CMD="echo zsh fzf"
  module_shell; module_shell
  assert_eq "1" "$(grep -c '>>> arch-postinstall >>>' "$HOME/.zshrc")"
}
test_shell_templates_not_overwritten() {
  _sh_setup; mkdir -p "$HOME/.config"; echo "mine" > "$HOME/.config/starship.toml"
  module_shell
  assert_eq "mine" "$(cat "$HOME/.config/starship.toml")"
  [[ -f "$HOME/.config/fastfetch/config.jsonc" ]] || fail "fastfetch config missing"
}
test_shell_chsh_only_when_needed() {
  _sh_setup; module_shell; assert_contains "$(cat "$CALLS")" "chsh -s /usr/bin/zsh"
  _sh_setup; _login_shell() { echo /usr/bin/zsh; }; module_shell
  assert_not_contains "$(cat "$CALLS")" "chsh"
}
test_shell_font_console_only() {
  _sh_setup; module_shell
  assert_contains "$(cat "$CALLS")" "gsettings set org.gnome.desktop.interface monospace-font-name JetBrainsMono Nerd Font Mono 12"
  assert_not_contains "$(cat "$CALLS")" "Ptyxis"
  assert_not_contains "$(cat "$CALLS")" "Legacy.Profile"
}
test_shell_font_ptyxis_and_gnome_terminal() {
  _sh_setup; PACMAN_INSTALLED_CMD="printf 'ptyxis\ngnome-terminal\n'"; module_shell
  assert_contains "$(cat "$CALLS")" "gsettings set org.gnome.Ptyxis use-system-font false"
  assert_contains "$(cat "$CALLS")" "gsettings set org.gnome.Ptyxis font-name JetBrainsMono Nerd Font Mono 12"
  assert_contains "$(cat "$CALLS")" "profiles:/:abc/ use-system-font false"
  assert_contains "$(cat "$CALLS")" "profiles:/:abc/ font JetBrainsMono Nerd Font Mono 12"
}
test_shell_oh_my_zsh_warning() {
  _sh_setup; printf 'source $ZSH/oh-my-zsh.sh\nplugins=(git)\n' > "$HOME/.zshrc"
  out=$(module_shell 2>&1)
  assert_contains "$out" "oh-my-zsh"
  module_shell 2> /dev/null; assert_contains "$(cat "$HOME/.zshrc")" 'source $ZSH/oh-my-zsh.sh'
  NOTES=(); module_shell 2> /dev/null; assert_contains "${NOTES[*]}" "oh-my-zsh"
}
test_shell_dry_run_writes_nothing() {
  _sh_setup; DRY_RUN=1; out=$(module_shell 2>&1)
  assert_contains "$out" "DRY: chsh -s /usr/bin/zsh"
  [[ ! -e "$HOME/.zshrc" ]] || fail "wrote zshrc"
}
test_shell_block_app_mode_arrows() {
  b=$(cat files/zshrc-block.zsh)
  assert_contains "$b" "bindkey '^[OA' history-substring-search-up"
  assert_contains "$b" "bindkey '^[OB' history-substring-search-down"
  assert_contains "$b" '[[ -n ${terminfo[kcuu1]} ]] && bindkey "${terminfo[kcuu1]}" history-substring-search-up'
  assert_contains "$b" '[[ -n ${terminfo[kcud1]} ]] && bindkey "${terminfo[kcud1]}" history-substring-search-down'
}
test_shell_oh_my_zsh_wording() {
  _sh_setup; printf 'source $ZSH/oh-my-zsh.sh\n' > "$HOME/.zshrc"
  out=$(module_shell 2>&1)
  assert_not_contains "$out" "reemplaza"
  assert_contains "$out" "compinit"
}
test_shell_block_editor_nano() { assert_contains "$(cat files/zshrc-block.zsh)" "export EDITOR=nano VISUAL=nano"; }
