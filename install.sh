#!/usr/bin/env bash
# arch-postinstall entry point: args, preflight, whiptail menu, host conf, module runner.

INSTALL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "$INSTALL_DIR/lib/common.sh"
# shellcheck disable=SC1091
source "$INSTALL_DIR/lib/detect.sh"

MODULES_DIR="$INSTALL_DIR/modules"

# _meta <module> <tag>: value of the "# @tag value" header line in modules/<module>.sh.
_meta() { sed -n "s/^# @$2 *//p" "$MODULES_DIR/$1.sh" 2> /dev/null | head -1; }
_is_optin() { grep -qx '# @optin' "$MODULES_DIR/$1.sh" 2> /dev/null; }

# Every modules/*.sh, sorted by its @order header.
mapfile -t ALL_MODULES < <(for f in "$MODULES_DIR"/*.sh; do
  m=${f##*/}; m=${m%.sh}; printf '%s %s\n' "$(_meta "$m" order)" "$m"
done | sort -n | cut -d' ' -f2)
unset f m
CONF_KEYS=(CPU GPU LAPTOP FS BOOTLOADER ENCRYPTED KERNELS BLUETOOTH MODULES PRINTING GAMING_LAUNCHERS SCX BRAVE ACCENT CLAUDE_SETUP_DIR SECUREBOOT)
MENU=0
ONLY=""

usage() {
  cat << 'USAGE'
Uso: install.sh [opciones]
  --menu         mostrar siempre el menú interactivo
  --dry-run      mostrar lo que se haría sin cambiar nada
  --only a,b     ejecutar solo esos módulos (sin menú)
  -h, --help     mostrar esta ayuda
USAGE
  echo "Módulos: ${ALL_MODULES[*]}"
  echo "Si un módulo necesita otro que aún no está aplicado (@deps), se ejecuta antes."
}

parse_args() {
  while (($#)); do
    case $1 in
      --menu) MENU=1 ;;
      --dry-run) DRY_RUN=1 ;;
      --only)
        [[ -n ${2:-} ]] || die "--only requiere una lista de módulos"
        ONLY=${2//,/ }
        local w
        for w in $ONLY; do
          [[ " ${ALL_MODULES[*]} " == *" $w "* ]] || die "Módulo desconocido: $w"
        done
        shift
        ;;
      -h | --help) usage; exit 0 ;;
      *) usage >&2; die "Opción desconocida: $1" ;;
    esac
    shift
  done
}

preflight() {
  [[ ${PREFLIGHT_UID:-$EUID} -ne 0 ]] || die "No ejecutes este script como root (yay lo rechaza); usa un usuario normal con sudo"
  [[ -f /etc/arch-release ]] || die "Este script solo funciona en Arch Linux"
  [[ ${SKIP_SUDO_CHECK:-0} == 1 ]] || sudo -v || die "Se necesita sudo"
  # Needed by the menu and GPU detection; installed even in dry-run (pciutils is not in base).
  DRY_RUN=0 pkg_install libnewt pciutils || die "No se pudieron instalar libnewt y pciutils"
}

defaults_from_detection() {
  CPU=$(detect_cpu) GPU=$(detect_gpu) LAPTOP=$(detect_laptop) FS=$(detect_fs)
  BOOTLOADER=$(detect_bootloader) ENCRYPTED=$(detect_encrypted)
  KERNELS=$(detect_kernels) BLUETOOTH=$(detect_bluetooth)
  PRINTING=0 GAMING_LAUNCHERS="" SCX=1 BRAVE=0 ACCENT=blue CLAUDE_SETUP_DIR="" SECUREBOOT=""
  local m list=()
  for m in "${ALL_MODULES[@]}"; do
    _is_optin "$m" && continue # only from the menu or --only
    [[ $m == snapshots && $FS != btrfs ]] && continue
    [[ $m == laptop && $LAPTOP == 0 ]] && continue
    if [[ $m == gpu && $GPU == unknown ]]; then
      warn "No se pudo detectar la GPU; se omite el módulo gpu"
      continue
    fi
    list+=("$m")
  done
  MODULES="${list[*]}"
}

save_conf() {
  local k
  if [[ "$DRY_RUN" == 1 ]]; then
    echo "DRY: write $1"
    return 0
  fi
  mkdir -p "$(dirname "$1")"
  for k in "${CONF_KEYS[@]}"; do printf '%s="%s"\n' "$k" "${!k-}"; done > "$1"
}

# whiptail checklist; prints the selected tags separated by spaces.
_checklist() {
  local title=$1 text=$2 sel=" $3 "; shift 3
  local items=() tag desc
  while (($#)); do
    tag=$1 desc=$2; shift 2
    items+=("$tag" "$desc" "$([[ $sel == *" $tag "* ]] && echo ON || echo OFF)")
  done
  whiptail --title "$title" --separate-output --checklist "$text" 20 70 10 "${items[@]}" 3>&1 1>&2 2>&3 | paste -sd' '
}

show_menu() {
  local sel opt m mods=()
  for m in "${ALL_MODULES[@]}"; do mods+=("$m" "$(_meta "$m" menu)"); done
  sel=$(_checklist "Módulos" "Qué instalar:" "$MODULES" "${mods[@]}") || die "Cancelado"
  MODULES=$sel
  local cur=""
  ((PRINTING)) && cur+=" printing"
  [[ " $GAMING_LAUNCHERS " == *" lutris "* ]] && cur+=" lutris"
  [[ " $GAMING_LAUNCHERS " == *" heroic "* ]] && cur+=" heroic"
  ((SCX)) && cur+=" scx"
  ((${BRAVE:-0})) && cur+=" brave"
  opt=$(_checklist "Opcionales" "Extras:" "$cur" \
    printing "Impresión" lutris "Lutris" heroic "Heroic" \
    scx "Planificador scx_lavd" brave "Navegador Brave") || die "Cancelado"
  PRINTING=0 SCX=0 BRAVE=0 GAMING_LAUNCHERS=""
  local o
  for o in $opt; do
    case $o in
      printing) PRINTING=1 ;;
      scx) SCX=1 ;;
      brave) BRAVE=1 ;;
      lutris | heroic) GAMING_LAUNCHERS="${GAMING_LAUNCHERS:+$GAMING_LAUNCHERS }$o" ;;
    esac
  done
  local a items=()
  for a in $ACCENTS; do items+=("$a" "$a" "$([[ $a == "${ACCENT:-blue}" ]] && echo ON || echo OFF)"); done
  ACCENT=$(whiptail --title "Color de acento" --radiolist "Acento de GNOME y de los iconos:" 18 60 8 \
    "${items[@]}" 3>&1 1>&2 2>&3) || die "Cancelado"
  whiptail --title "Confirmar" --yesno "CPU: $CPU
GPU: $GPU
Portátil: $LAPTOP
Sistema de archivos: $FS
Bootloader: $BOOTLOADER
Cifrado: $ENCRYPTED
Kernels: $KERNELS
Acento: $ACCENT

Módulos: $MODULES

¿Continuar?" 20 70 || die "Cancelado"
}

# normalize_accent: validate ACCENT once so modules never repeat the warning.
normalize_accent() { ACCENT=$(accent_value); }

# resolve_modules <list>: the list plus the dependencies (@deps) it is missing, in ALL_MODULES order.
# A dependency whose module_<dep>_done check passes is already applied and is not added.
resolve_modules() {
  local want=" $1 " m d added=1
  while ((added)); do
    added=0
    for m in $want; do
      for d in $(_meta "$m" deps); do
        [[ $want == *" $d "* ]] && continue
        # shellcheck disable=SC1090
        [[ -f "$MODULES_DIR/$d.sh" ]] && source "$MODULES_DIR/$d.sh"
        declare -F "module_${d}_done" > /dev/null && "module_${d}_done" && continue
        log "Se añade el módulo $d: lo necesita $m"
        want+="$d " added=1
      done
    done
  done
  local list=()
  for m in "${ALL_MODULES[@]}"; do [[ $want == *" $m "* ]] && list+=("$m"); done
  echo "${list[*]}"
}

# run_modules <list>: run the listed modules in ALL_MODULES order.
# Dies at the first module that returns non-zero or records a failed step (FAILED_CMD).
run_modules() {
  local m rc want=" $1 "
  for m in "${ALL_MODULES[@]}"; do
    [[ $want == *" $m "* ]] || continue
    [[ -f "$MODULES_DIR/$m.sh" ]] || die "Falló el módulo $m (no existe $MODULES_DIR/$m.sh)"
    # shellcheck disable=SC1090
    source "$MODULES_DIR/$m.sh"
    log "== Módulo $m =="
    FAILED_CMD=""
    "module_$m" && rc=0 || rc=$?
    [[ $rc == 0 && -z "$FAILED_CMD" ]] || die "Falló el módulo $m${FAILED_CMD:+: $FAILED_CMD}"
  done
}

main() {
  set -uo pipefail
  parse_args "$@"
  local logdir="$HOME/.local/state/arch-postinstall"
  mkdir -p "$logdir"
  LOG_FILE="$logdir/$(date +%Y-%m-%d_%H-%M-%S).log"
  preflight
  if [[ ${SKIP_SUDO_CHECK:-0} != 1 ]]; then
    # Keep the sudo timestamp fresh; stops when this script dies.
    while kill -0 $$ 2> /dev/null; do sudo -n true 2> /dev/null; sleep 50; done &
    trap 'kill $! 2> /dev/null' EXIT
  fi

  local conf="$INSTALL_DIR/host.conf" interactive=0
  if [[ -f $conf ]]; then
    # shellcheck disable=SC1090
    source "$conf"
  else
    defaults_from_detection
    [[ -z $ONLY ]] && interactive=1
  fi
  [[ $MENU == 1 && -z $ONLY ]] && interactive=1
  if ((interactive)); then
    show_menu
    save_conf "$conf"
    [[ "$DRY_RUN" == 1 ]] || log "Configuración guardada en $conf"
  fi
  [[ -n $ONLY ]] && MODULES=$ONLY
  normalize_accent

  run_modules "$(resolve_modules "$MODULES")"
  print_notes
  log "Registro: $LOG_FILE"
}

[[ ${BASH_SOURCE[0]} == "$0" ]] && main "$@"
