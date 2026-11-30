# Dev module: Docker (for Sail), CLI tools, Node via fnm, Python via uv, VS Code.
# Sourced by install.sh; entry point is module_dev.
# @order 90
# @menu Desarrollo
# @deps base

_VSCODE_FONT="'JetBrainsMono Nerd Font Mono'"
_DEV_FILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../files" && pwd)"

# State queries (test seams).
_fnm_has_lts() { fnm list 2> /dev/null | grep -qi lts; }
_vscode_installed_exts() { code --list-extensions 2> /dev/null | tr '[:upper:]' '[:lower:]'; }
_has_code() { command -v code > /dev/null 2>&1; }

# _vscode_src: claude-setup's VS Code config when present, else the copy vendored in files/vscode.
_vscode_src() {
  local d="${CLAUDE_SETUP_DIR:-$HOME/Proyectos/claude-setup}/config/vscode"
  [[ -f "$d/extensions.txt" && -f "$d/settings.json" ]] && echo "$d" || echo "$_DEV_FILES_DIR/vscode"
}

# _dev_vscode <settings.json>: install listed extensions; copy settings only when absent.
_dev_vscode() {
  local dst=$1 src id have
  src=$(_vscode_src)
  have=" $(_vscode_installed_exts | tr '\n' ' ') "
  while IFS= read -r id || [[ -n "$id" ]]; do
    id=${id%$'\r'}
    [[ -z "$id" || "$id" == \#* ]] && continue
    [[ "$have" == *" ${id,,} "* ]] && continue
    soft_run code --install-extension "$id"
  done < "$src/extensions.txt"
  if [[ -e "$dst" ]]; then
    cmp -s "$dst" "$src/settings.json" || note "Ya tienes $dst: compáralo a mano con $src/settings.json"
  else
    [[ "$DRY_RUN" == 1 ]] || mkdir -p "$(dirname "$dst")"
    write_file "$dst" "$(cat "$src/settings.json")"
  fi
}

# _dev_vscode_all <settings.json>: extensions + settings, then the font unless already set.
_dev_vscode_all() {
  if [[ "$DRY_RUN" != 1 ]] && ! _has_code; then
    warn "No se encontró el comando code; se omiten las extensiones y ajustes de VS Code"
    return 0
  fi
  _dev_vscode "$1"
  [[ -f "$1" ]] && grep -q '"editor.fontFamily"' "$1" && return 0
  set_vscode_font "$1"
}

# set_vscode_font <settings.json>: set the font keys only when absent.
set_vscode_font() {
  local f=$1 tmp
  if [[ "$DRY_RUN" == 1 ]]; then
    echo "DRY: write $f"
    return 0
  fi
  mkdir -p "$(dirname "$f")" || return 1
  if [[ ! -e "$f" ]]; then
    jq -n --arg v "$_VSCODE_FONT" \
      '{"editor.fontFamily":$v,"terminal.integrated.fontFamily":$v}' > "$f"
    return
  fi
  if ! jq -e . "$f" > /dev/null 2>&1; then
    warn "No se pudo editar $f (¿JSON con comentarios?). Añade a mano:"
    warn "  \"editor.fontFamily\": \"$_VSCODE_FONT\","
    warn "  \"terminal.integrated.fontFamily\": \"$_VSCODE_FONT\""
    return 0
  fi
  tmp=$(mktemp "$f.XXXXXX") || return 1
  if jq --arg v "$_VSCODE_FONT" \
    '.["editor.fontFamily"] //= $v | .["terminal.integrated.fontFamily"] //= $v' "$f" > "$tmp"; then
    cmp -s "$f" "$tmp" && { rm -f "$tmp"; return 0; }
    cp -p "$f" "$f.bak" && mv "$tmp" "$f"
  else
    rm -f "$tmp"
    return 1
  fi
}

_dev_docker_prep() {
  local d="$ROOT/var/lib/docker"
  [[ "$FS" == btrfs ]] || return 0
  if [[ -e "$d" ]]; then
    _is_subvolume "$d" && return 0
    note "/var/lib/docker ya existe como directorio normal: sus datos quedan dentro de los snapshots"
  else
    run $SUDO btrfs subvolume create "$d"
  fi
}

_dev_docker_config() {
  local f="$ROOT/etc/docker/daemon.json"
  if [[ ! -e "$f" ]]; then
    run $SUDO mkdir -p "$(dirname "$f")"
    write_file "$f" '{"log-driver":"json-file","log-opts":{"max-size":"10m","max-file":"3"}}' sudo
  fi
  write_file "$ROOT/etc/sysctl.d/80-dev.conf" "fs.inotify.max_user_watches = 524288
fs.inotify.max_user_instances = 1024" sudo
  run $SUDO sysctl --system
  enable_service docker.socket
  add_group docker
  note "Cierra sesión para usar docker sin sudo (el grupo docker equivale a root)"
}

_dev_fnm_shell() {
  write_block "$HOME/.zshrc" '(( $+commands[fnm] )) && eval "$(fnm env --use-on-cd --shell zsh)"' dev
}

module_dev() {
  log "Configurando entorno de desarrollo..."
  _dev_docker_prep || return 1
  pkg_install docker docker-compose docker-buildx ripgrep jq fd fzf bat eza fnm uv
  _dev_docker_config

  if ! _fnm_has_lts; then
    run fnm install --lts
    run fnm default lts-latest
  fi
  _dev_fnm_shell

  # The repo "code" (OSS build) conflicts with visual-studio-code-bin: keep it if present.
  local vs="$HOME/.config/Code/User/settings.json"
  if is_installed code; then
    vs="$HOME/.config/Code - OSS/User/settings.json"
  else
    aur_install visual-studio-code-bin
  fi
  _dev_vscode_all "$vs"
  return 0
}
