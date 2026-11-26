# Btrfs snapshots module: snapper + snap-pac + bootloader integration.
# Sourced by install.sh; entry point is module_snapshots.

# State queries (test seams). They never mutate anything.
_snapper_configured() {
  local -a s=(); [[ -n "$SUDO" ]] && s=($SUDO -n)
  "${s[@]}" snapper -c root list > /dev/null 2>&1
}
_is_mountpoint() { findmnt "$1" > /dev/null 2>&1; }

module_snapshots() {
  if [[ "$FS" != btrfs ]]; then
    log "Snapshots: el sistema de archivos no es btrfs, se omite"
    return 0
  fi
  pkg_install snapper snap-pac

  if ! _snapper_configured; then
    if _is_mountpoint "$ROOT/.snapshots"; then
      run $SUDO umount "$ROOT/.snapshots"
      run $SUDO snapper -c root create-config /
      run $SUDO btrfs subvolume delete "$ROOT/.snapshots"
      run $SUDO mkdir "$ROOT/.snapshots"
      run $SUDO mount -a
      run $SUDO chmod 750 "$ROOT/.snapshots"
    else
      run $SUDO snapper -c root create-config /
    fi
  fi

  run $SUDO snapper -c root set-config TIMELINE_LIMIT_HOURLY=5 TIMELINE_LIMIT_DAILY=7 \
    TIMELINE_LIMIT_WEEKLY=0 TIMELINE_LIMIT_MONTHLY=0 TIMELINE_LIMIT_YEARLY=0
  enable_service snapper-timeline.timer
  enable_service snapper-cleanup.timer

  case "$BOOTLOADER" in
    grub)
      pkg_install grub-btrfs
      enable_service grub-btrfsd.service ;;
    limine) aur_install limine-snapper-sync ;;
    *) note "Rollback manual: arranca un snapshot desde el menú del cargador o restaura con snapper rollback" ;;
  esac
}
