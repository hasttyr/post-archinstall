# Btrfs snapshots module: snapper + snap-pac + bootloader integration.
# Sourced by install.sh; entry point is module_snapshots.
# @order 20
# @menu Snapshots btrfs
# @deps base

# State queries (test seams). They never mutate anything.
_snapper_configured() { [[ -e "$ROOT/etc/snapper/configs/root" ]]; }
_is_mountpoint() { findmnt "$1" > /dev/null 2>&1; }

# Arch wiki sequence for a pre-existing /.snapshots mount; stops at the first failure.
_snapper_remount() {
  local step
  run $SUDO umount "$ROOT/.snapshots" || step=umount
  [[ -n "${step:-}" ]] || run $SUDO rmdir "$ROOT/.snapshots" || step="rmdir"
  [[ -n "${step:-}" ]] || run $SUDO snapper -c root create-config / || step="create-config"
  [[ -n "${step:-}" ]] || run $SUDO btrfs subvolume delete "$ROOT/.snapshots" || step="btrfs subvolume delete"
  [[ -n "${step:-}" ]] || run $SUDO mkdir "$ROOT/.snapshots" || step="mkdir"
  [[ -n "${step:-}" ]] || run $SUDO mount -a || step="mount -a"
  [[ -n "${step:-}" ]] || run $SUDO chmod 750 "$ROOT/.snapshots" || step="chmod"
  [[ -z "${step:-}" ]] || { warn "Falló el paso '$step' al preparar /.snapshots; se detiene"; return 1; }
}

module_snapshots() {
  if [[ "$FS" != btrfs ]]; then
    log "Snapshots: el sistema de archivos no es btrfs, se omite"
    return 0
  fi
  pkg_install snapper snap-pac

  if ! _snapper_configured; then
    if _is_mountpoint "$ROOT/.snapshots"; then
      _snapper_remount || return 1
    else
      run $SUDO snapper -c root create-config / || { warn "Falló: snapper create-config"; return 1; }
    fi
  fi

  run $SUDO snapper -c root set-config TIMELINE_LIMIT_HOURLY=5 TIMELINE_LIMIT_DAILY=7 \
    TIMELINE_LIMIT_WEEKLY=0 TIMELINE_LIMIT_MONTHLY=0 TIMELINE_LIMIT_YEARLY=0 || return 1
  enable_service snapper-timeline.timer
  enable_service snapper-cleanup.timer

  case "$BOOTLOADER" in
    grub)
      pkg_install grub-btrfs
      enable_service grub-btrfsd.service ;;
    limine) aur_install limine-snapper-sync ;;
    *) note "Rollback manual desde un live USB: sigue la sección «Rollback» del README" ;;
  esac
}
