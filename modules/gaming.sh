# Gaming module. Sourced by install.sh; entry point is module_gaming.
# @order 80
# @menu Gaming
# @deps base

# State queries (test seams).
declare -F _pkg_exists > /dev/null || _pkg_exists() { pacman -Si "$1" > /dev/null 2>&1; }
_group_exists() { getent group "$1" > /dev/null 2>&1; }
_ntsync_available() { modinfo ntsync > /dev/null 2>&1; }
_mutter_keys() { gsettings list-keys org.gnome.mutter 2> /dev/null; }
_mutter_features() { gsettings get org.gnome.mutter experimental-features 2> /dev/null; }
_user_unit_active() { systemctl --user is-active --quiet "$1" 2> /dev/null; }

# _vrr_merge: add the VRR features to the current GVariant list, keeping existing items.
# Prints the new list, or nothing when no change is needed.
_vrr_merge() {
  local cur item changed=0 f
  local -a items=()
  cur=$(_mutter_features)
  cur=${cur#@as }; cur=${cur#\[}; cur=${cur%\]}
  while IFS= read -r item; do
    item=${item#"${item%%[![:space:]]*}"}; item=${item%"${item##*[![:space:]]}"}
    item=${item#\'}; item=${item%\'}
    [[ -n "$item" ]] && items+=("$item")
  done < <(tr ',' '\n' <<< "$cur")
  for f in variable-refresh-rate scale-monitor-framebuffer; do
    [[ " ${items[*]} " == *" $f "* ]] && continue
    items+=("$f"); changed=1
  done
  ((changed)) || return 0
  local out="" i
  for i in "${items[@]}"; do out+="${out:+, }'$i'"; done
  printf '[%s]' "$out"
}

_gaming_vrr() {
  local new
  if ! grep -qxF experimental-features <<< "$(_mutter_keys)"; then
    note "VRR/escalado: actívalos en Configuración → Pantallas"
    return 0
  fi
  new=$(_vrr_merge)
  [[ -n "$new" ]] || return 0
  run gsettings set org.gnome.mutter experimental-features "$new"
}

module_gaming() {
  log "Configurando gaming..."
  pkg_install steam gamemode lib32-gamemode gamescope mangohud lib32-mangohud
  if [[ "$DRY_RUN" == 1 ]]; then
    log "dry-run: se omite añadir el grupo gamemode"
  elif _group_exists gamemode; then
    add_group gamemode
  fi
  # shellcheck disable=SC2046
  pkg_install $(kernel_headers)
  aur_install protonup-qt xpadneo-dkms
  if _pkg_exists steam-devices; then pkg_install steam-devices; fi

  write_file "$ROOT/etc/sysctl.d/80-gaming.conf" "vm.max_map_count = 2147483642" sudo
  run $SUDO sysctl --system

  if _ntsync_available; then
    write_file "$ROOT/etc/modules-load.d/ntsync.conf" "ntsync" sudo
    run $SUDO modprobe ntsync
  fi

  if [[ "$SCX" == 1 ]]; then
    pkg_install scx-scheds scx-tools
    write_file "$ROOT/etc/scx_loader.toml" $'default_sched = "scx_lavd"\ndefault_mode = "Auto"' sudo
    enable_service scx_loader.service
  fi

  _gaming_vrr

  [[ " $GAMING_LAUNCHERS " == *" lutris "* ]] && pkg_install lutris
  [[ " $GAMING_LAUNCHERS " == *" heroic "* ]] && aur_install heroic-games-launcher-bin

  local u
  for u in pipewire-pulse wireplumber; do
    _user_unit_active "$u" && continue
    pkg_install pipewire-pulse wireplumber
    enable_service "$u.service" --user
  done

  note "Juegos con anticheat de kernel (Valorant, etc.) no funcionan en Linux"
  return 0
}
