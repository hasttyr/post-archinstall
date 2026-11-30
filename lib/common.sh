#!/usr/bin/env bash
# Shared helpers for arch-postinstall. Meant to be sourced, not executed.

DRY_RUN="${DRY_RUN:-0}"
LOG_FILE="${LOG_FILE:-}"
PACMAN_INSTALLED_CMD="${PACMAN_INSTALLED_CMD:-pacman -Qq}"
SUDO="${SUDO-sudo}"
NOTES=()
FAILED_CMD=""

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
# On failure records the command in FAILED_CMD (checked by install.sh) and returns its rc.
run() {
  local rc
  log "+ $*"
  if [[ "$DRY_RUN" == 1 ]]; then
    echo "DRY: $*"
    return 0
  fi
  "$@" && return 0
  rc=$?
  FAILED_CMD="$*"
  warn "Falló: $*"
  return "$rc"
}

# soft_run <cmd...>: like run, but a failure only warns (FAILED_CMD kept as it was).
soft_run() {
  local saved=${FAILED_CMD-}
  run "$@" && return 0
  FAILED_CMD=$saved
  return 0
}

ACCENTS="blue purple pink red orange yellow green slate"
# accent_value: $ACCENT when it is a GNOME accent with a MacTahoe icon variant, else blue.
accent_value() {
  local a=${ACCENT:-blue}
  if [[ " $ACCENTS " != *" $a "* ]]; then
    warn "Color de acento no válido: $a; se usa blue"
    a=blue
  fi
  echo "$a"
}
# accent_icon: MacTahoe icon variant for the accent (GNOME slate is MacTahoe grey).
accent_icon() { local a; a=$(accent_value); [[ $a == slate ]] && a=grey; echo "$a"; }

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

# State query (test seam).
_has_yay() { command -v yay > /dev/null 2>&1; }

# State query (test seam): a btrfs subvolume root always has inode 256.
_is_subvolume() { [[ "$(stat -c %i "$1" 2> /dev/null)" == 256 ]]; }

# State query (test seam): systemd-boot loader entry files.
_loader_entries() {
  local -a sudo_n=()
  # shellcheck disable=SC2206 # $SUDO is "" or a command plus its flags
  [[ -n "$SUDO" ]] && sudo_n=($SUDO -n)
  "${sudo_n[@]}" find "$ROOT/boot/loader/entries" -maxdepth 1 -name '*.conf' 2> /dev/null
}

# shellcheck disable=SC2086 # $SUDO is "" or "sudo": must split
pkg_install() { _install_missing $SUDO pacman -S --needed --noconfirm -- "$@"; }
aur_install() {
  if [[ "$DRY_RUN" != 1 ]] && ! _has_yay; then
    FAILED_CMD="yay -S $*"
    warn "yay no está instalado: ejecuta primero el módulo base"
    return 1
  fi
  _install_missing yay -S --needed --noconfirm -- "$@"
}

# _lts_expected: linux-lts is installed or will be (base module selected).
_lts_expected() { [[ " ${MODULES-} " == *" base "* ]] || is_installed linux-lts; }

# kernel_headers: print the header packages for KERNELS, plus linux-lts when expected.
kernel_headers() {
  local k out=()
  for k in ${KERNELS-}; do out+=("$k-headers"); done
  [[ " ${KERNELS-} " != *" linux-lts "* ]] && _lts_expected && out+=(linux-lts-headers)
  printf '%s' "${out[*]}"
}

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
  printf '%s\n' "$content" | _priv "$s" tee "$path" > /dev/null && return 0
  FAILED_CMD="write $path"
  warn "Falló: write $path"
  return 1
}

# _current <path> <sudo|"">: print the file (nothing if absent); fail if unreadable.
_current() {
  local out
  _priv "$2" test -e "$1" || return 0
  out=$(_priv "$2" cat "$1") || { warn "cannot read $1"; return 1; }
  printf '%s' "$out"
}

ensure_line() {
  local file=$1 line=$2 s=${3:-} cur
  cur=$(_current "$file" "$s") || return 1
  grep -qxF -- "$line" <<< "$cur" && return 0
  if [[ -n "$cur" ]]; then _store "$file" "$cur"$'\n'"$line" "$s"; else _store "$file" "$line" "$s"; fi
}

write_file() {
  local path=$1 content=$2 s=${3:-}
  local cur
  cur=$(_current "$path" "$s") || return 1
  [[ -e "$path" || "$s" == sudo ]] && [[ "$cur" == "$content" ]] && return 0
  _store "$path" "$content" "$s"
}

# write_block <file> <content> [name]: replace the managed block in place, or
# append it when absent. Refuses (non-zero) on an unterminated start marker.
write_block() {
  local file=$1 content=$2 name=${3:-} tag=arch-postinstall cur new rc
  [[ -n "$name" ]] && tag="arch-postinstall:$name"
  local start="# >>> $tag >>>" end="# <<< $tag <<<"
  cur=$(_current "$file" "") || return 1
  local block="$start"$'\n'"$content"$'\n'"$end"
  new=$(BLK="$block" awk -v s="$start" -v e="$end" '
    $0==s && !done {print ENVIRON["BLK"]; skip=1; done=1; next}
    skip && $0==e {skip=0; next}
    !skip
    END {exit skip ? 2 : (done ? 0 : 3)}' <<< "$cur") && rc=0 || rc=$?
  case $rc in
    0) ;;
    2) warn "unterminated block marker in $file; not modifying"; return 1 ;;
    3) new="$block"; [[ -n "$cur" ]] && new="$cur"$'\n'"$block" ;;
    *) return "$rc" ;;
  esac
  [[ "$new" == "$cur" ]] && return 0
  _store "$file" "$new" ""
}

# _has_token <line> <token>: whole-word match.
_has_token() { [[ " $1 " == *" $2 "* ]]; }

# _token_awk <kind> <param>: stdin -> stdout, token added where the kind says (test seam).
_token_awk() {
  awk -v kind="$1" -v p="$2" '
    function has(s,   n, a, i) { n = split(s, a, /[ \t"]+/); for (i = 1; i <= n; i++) if (a[i] == p) return 1; return 0 }
    kind == "cmdline" { sub(/[ \t]+$/, ""); if (!has($0)) $0 = $0 " " p; print; next }
    kind == "entry" && /^options[ \t]/ { if (!has($0)) $0 = $0 " " p; print; next }
    kind == "grub" && /^GRUB_CMDLINE_LINUX_DEFAULT=/ {
      if (!has($0)) { q = substr($0, length($0), 1); $0 = substr($0, 1, length($0) - 1) " " p q }
      print; next }
    { print }'
}

# _append_token <kind> <file> <param>: add the token to the file when absent.
# Returns 0 changed, 1 token already present, 2 nothing to edit (absent/empty file),
# 3 error (unreadable file, awk failure or empty output, failed write). Never writes empty content.
#   kind cmdline: whole file is one line, token appended.
#   kind entry:   `options` lines, token appended.
#   kind grub:    GRUB_CMDLINE_LINUX_DEFAULT="...", token inserted before the closing quote.
_append_token() {
  local kind=$1 file=$2 param=$3 cur new
  cur=$(_current "$file" sudo) || return 3
  [[ -n "$cur" ]] || return 2
  new=$(_token_awk "$kind" "$param" <<< "$cur") || return 3
  [[ -n "$new" ]] || return 3
  [[ "$new" == "$cur" ]] && return 1
  _store "$file" "$new" sudo || return 3
}

add_kernel_param() {
  local param=$1 f rc seen=0
  case "$BOOTLOADER" in
    systemd-boot)
      if _priv sudo test -e "$ROOT/etc/kernel/cmdline"; then
        _append_token cmdline "$ROOT/etc/kernel/cmdline" "$param"; rc=$?
        _kp_result "$rc" "$ROOT/etc/kernel/cmdline" && seen=1
        [[ $rc == 0 ]] && run $SUDO mkinitcpio -P
      else
        while IFS= read -r f; do
          [[ -n "$f" ]] || continue
          _append_token entry "$f" "$param"; rc=$?
          _kp_result "$rc" "$f" && seen=1
        done < <(_loader_entries)
      fi ;;
    grub)
      _append_token grub "$ROOT/etc/default/grub" "$param"; rc=$?
      _kp_result "$rc" "$ROOT/etc/default/grub" && seen=1
      [[ $rc == 0 ]] && run $SUDO grub-mkconfig -o /boot/grub/grub.cfg ;;
  esac
  if ((!seen)); then
    warn "No se pudo añadir $param a la configuración de arranque"
    note "Añade el parámetro de arranque $param a mano en tu gestor de arranque"
  fi
  return 0
}

# _kp_result <rc> <file>: warn on rc 3; succeed when the file was edited or already had the token.
_kp_result() {
  [[ $1 == 3 ]] && warn "No se pudo editar $2; no se modificó"
  [[ $1 == 0 || $1 == 1 ]]
}

# enable_service <unit> [--user] [--no-start]: --no-start enables without --now.
enable_service() {
  local unit=$1 scope="" now=--now pre=$SUDO a
  shift
  for a in "$@"; do
    case "$a" in
      --user) scope=--user; pre="" ;;
      --no-start) now="" ;;
    esac
  done
  systemctl ${scope:+"$scope"} is-enabled --quiet "$unit" 2> /dev/null && return 0
  run $pre systemctl ${scope:+"$scope"} enable ${now:+"$now"} "$unit"
}

add_group() {
  local g=$1 u=${USER:-$(id -un)}
  id -nG "$u" | tr ' ' '\n' | grep -qxF -- "$g" && return 0
  run $SUDO usermod -aG "$g" "$u"
}
