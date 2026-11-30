# Shell module. Sourced by install.sh; entry point is module_shell.
# @order 70
# @menu Shell

_SHELL_FILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../files" && pwd)"
_SHELL_FONT="JetBrainsMono Nerd Font Mono 12"

# State queries (test seams).
_login_shell() { getent passwd "${USER:-$(id -un)}" | cut -d: -f7; }
_gnome_terminal_profile() {
  local id
  id=$(gsettings get org.gnome.Terminal.ProfilesList default 2> /dev/null) || return 1
  id=${id//\'/}
  [[ -n "$id" ]] && printf 'org.gnome.Terminal.Legacy.Profile:/org/gnome/terminal/legacy/profiles:/:%s/' "$id"
}

_shell_terminal_font() {
  local schema
  if is_installed ptyxis; then
    run gsettings set org.gnome.Ptyxis use-system-font false
    run gsettings set org.gnome.Ptyxis font-name "$_SHELL_FONT"
  fi
  if is_installed gnome-terminal && schema=$(_gnome_terminal_profile); then
    run gsettings set "$schema" use-system-font false
    run gsettings set "$schema" font "$_SHELL_FONT"
  fi
  # GNOME Console (kgx) has no per-profile font; this key covers it and is the fallback.
  run gsettings set org.gnome.desktop.interface monospace-font-name "$_SHELL_FONT"
}

# _shell_seed <template> <target>: copy only when the target is missing.
_shell_seed() {
  [[ -e "$2" ]] && return 0
  [[ "$DRY_RUN" == 1 ]] || mkdir -p "$(dirname "$2")"
  write_file "$2" "$(cat "$1")"
}

module_shell() {
  log "Configurando shell..."
  pkg_install zsh zsh-completions zsh-autosuggestions zsh-syntax-highlighting \
    zsh-history-substring-search fzf zoxide starship eza bat fastfetch nano

  [[ "$(_login_shell)" == /usr/bin/zsh ]] || run chsh -s /usr/bin/zsh

  local zshrc="$HOME/.zshrc"
  if [[ -f "$zshrc" ]] && grep -q 'oh-my-zsh\.sh' "$zshrc"; then
    warn "Tu ~/.zshrc carga oh-my-zsh: seguirá cargándose junto al bloque gestionado (compinit duplicado, arranque más lento)"
    note "Elimina las líneas de oh-my-zsh de ~/.zshrc: se carga junto al bloque gestionado y lo ralentiza (no se tocan automáticamente)"
  fi
  write_block "$zshrc" "$(cat "$_SHELL_FILES_DIR/zshrc-block.zsh")"

  _shell_seed "$_SHELL_FILES_DIR/starship.toml" "$HOME/.config/starship.toml"
  _shell_seed "$_SHELL_FILES_DIR/fastfetch.jsonc" "$HOME/.config/fastfetch/config.jsonc"

  _shell_terminal_font
  return 0
}
