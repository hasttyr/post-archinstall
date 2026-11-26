#!/usr/bin/env bash
# Shared helpers for arch-postinstall. Meant to be sourced, not executed.

DRY_RUN="${DRY_RUN:-0}"
LOG_FILE="${LOG_FILE:-}"
PACMAN_INSTALLED_CMD="${PACMAN_INSTALLED_CMD:-pacman -Qq}"
SUDO="${SUDO-sudo}"
NOTES=()

log()  { _emit "$*"; }
warn() { _emit "WARN: $*"; }
die()  { _emit "ERROR: $*"; exit 1; }

_emit() {
  printf '%s\n' "$1" >&2
  [[ -n "$LOG_FILE" ]] && printf '%s\n' "$1" >> "$LOG_FILE"
  return 0
}

note() { NOTES+=("$*"); }
print_notes() {
  ((${#NOTES[@]})) || return 0
  printf 'Notas:\n'
  printf '  - %s\n' "${NOTES[@]}"
}

# run <cmd...>: log and execute; with DRY_RUN=1 only print it.
run() {
  log "+ $*"
  if [[ "$DRY_RUN" == 1 ]]; then
    echo "DRY: $*"
    return 0
  fi
  "$@"
}

is_installed() {
  eval "$PACMAN_INSTALLED_CMD" | grep -qxF -- "$1"
}

# _install_missing <installer cmd...> -- <pkgs...>
_install_missing() {
  local -a cmd=() todo=()
  while [[ $1 != -- ]]; do cmd+=("$1"); shift; done
  shift
  local p
  for p in "$@"; do is_installed "$p" || todo+=("$p"); done
  ((${#todo[@]})) || return 0
  run "${cmd[@]}" "${todo[@]}"
}

pkg_install() { _install_missing $SUDO pacman -S --needed --noconfirm -- "$@"; }
aur_install() { _install_missing yay -S --needed --noconfirm -- "$@"; }

# _priv <sudo|""> <cmd...>: run cmd, through $SUDO when the first arg is "sudo".
_priv() {
  local s=$1; shift
  if [[ "$s" == sudo ]]; then $SUDO "$@"; else "$@"; fi
}

# _store <path> <content> <sudo|"">
# Shared tail of the file helpers: dry-run print, one-time .bak, write.
_store() {
  local path=$1 content=$2 s=$3
  if [[ "$DRY_RUN" == 1 ]]; then
    echo "DRY: write $path"
    return 0
  fi
  log "write $path"
  if _priv "$s" test -e "$path" && ! _priv "$s" test -e "$path.bak"; then
    _priv "$s" cp -p "$path" "$path.bak"
  fi
  printf '%s\n' "$content" | _priv "$s" tee "$path" > /dev/null
}

_current() { _priv "$2" cat "$1" 2> /dev/null; }

ensure_line() {
  local file=$1 line=$2 s=${3:-} cur
  cur=$(_current "$file" "$s")
  grep -qxF -- "$line" <<< "$cur" && return 0
  if [[ -n "$cur" ]]; then _store "$file" "$cur"$'\n'"$line" "$s"; else _store "$file" "$line" "$s"; fi
}

write_file() {
  local path=$1 content=$2 s=${3:-}
  [[ -e "$path" || "$s" == sudo ]] && [[ "$(_current "$path" "$s")" == "$content" ]] && return 0
  _store "$path" "$content" "$s"
}

# write_block <file> <content> [name]: replace or append a managed block.
write_block() {
  local file=$1 content=$2 name=${3:-} tag=arch-postinstall cur rest new
  [[ -n "$name" ]] && tag="arch-postinstall:$name"
  local start="# >>> $tag >>>" end="# <<< $tag <<<"
  cur=$(_current "$file" "")
  rest=$(awk -v s="$start" -v e="$end" '$0==s{skip=1;next} $0==e{skip=0;next} !skip' <<< "$cur")
  new="$start"$'\n'"$content"$'\n'"$end"
  [[ -n "$rest" ]] && new="$rest"$'\n'"$new"
  [[ "$new" == "$cur" ]] && return 0
  _store "$file" "$new" ""
}

enable_service() {
  local unit=$1 scope=${2:-} pre=$SUDO
  [[ "$scope" == --user ]] && pre=""
  systemctl ${scope:+"$scope"} is-enabled --quiet "$unit" 2> /dev/null && return 0
  run $pre systemctl ${scope:+"$scope"} enable --now "$unit"
}

add_group() {
  local g=$1 u=${USER:-$(id -un)}
  id -nG "$u" | tr ' ' '\n' | grep -qxF -- "$g" && return 0
  run $SUDO usermod -aG "$g" "$u"
}
