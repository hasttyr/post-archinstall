# Desktop module: fonts, codecs, portals and optional bluetooth/printing.
# Sourced by install.sh; entry point is module_desktop.
# @order 50
# @menu Escritorio
# @deps base

# _firefox_lang: langpack suffix for $LANG; other Spanish variants fall back to es-mx.
_firefox_lang() {
  case "${LANG:-}" in
    es_AR*) echo es-ar ;; es_CL*) echo es-cl ;; es_ES*) echo es-es ;; *) echo es-mx ;;
  esac
}

_desktop_browsers() {
  local lang region pol="$ROOT/etc/firefox/policies/policies.json"
  lang=$(_firefox_lang); region=${lang#*-}
  pkg_install firefox "firefox-i18n-$lang"
  # Pin the UI language: es_CO and similar have no langpack of their own. Keep user policies.
  if ! _priv sudo test -e "$pol"; then
    run $SUDO mkdir -p "$(dirname "$pol")"
    write_file "$pol" "{\"policies\":{\"RequestedLocales\":[\"es-${region^^}\"]}}" sudo
  else
    note "Ya existe $pol: añade \"RequestedLocales\": [\"es-${region^^}\"] para fijar Firefox en español"
  fi
  aur_install google-chrome
  [[ "${BRAVE:-0}" == 1 ]] && aur_install brave-bin
  return 0
}

_desktop_gnome() {
  local accent
  accent=$(accent_value)
  run gsettings set org.gnome.desktop.peripherals.touchpad tap-to-click true
  run gsettings set org.gnome.settings-daemon.plugins.color night-light-enabled true
  run gsettings set org.gnome.settings-daemon.plugins.color night-light-schedule-automatic true
  run gsettings set org.gnome.desktop.wm.preferences button-layout 'close,minimize,maximize:appmenu'
  run gsettings set org.gnome.desktop.interface color-scheme prefer-dark
  run gsettings set org.gnome.desktop.interface accent-color "$accent"
  run gsettings set org.gnome.desktop.interface font-name 'Roboto 11'
  run gsettings set org.gnome.desktop.interface document-font-name 'Roboto 12'
}

_flatpak_apps() { flatpak list --app --columns=application 2> /dev/null; }

# Unused pieces of the gnome group (tecla stays: gnome-control-center needs it). flatpak last.
_DEBLOAT_PKGS=(malcontent gnome-software epiphany evince
  gnome-remote-desktop gnome-connections gnome-user-share rygel orca
  gnome-tour yelp gnome-user-docs
  gnome-maps gnome-weather gnome-contacts gnome-calendar gnome-clocks gnome-music decibels
  snapshot simple-scan gnome-characters gnome-logs gnome-font-viewer
  flatpak)

# _desktop_debloat: remove the unused GNOME apps in one transaction.
_desktop_debloat() {
  local p rm=()
  for p in "${_DEBLOAT_PKGS[@]}"; do
    is_installed "$p" || continue
    if [[ $p == flatpak && -n "$(_flatpak_apps)" ]]; then
      note "Se mantiene flatpak: tienes apps instaladas (flatpak list --app)"
      continue
    fi
    rm+=("$p")
  done
  ((${#rm[@]})) || return 0
  # shellcheck disable=SC2086 # $SUDO is "" or "sudo": must split
  soft_run $SUDO pacman -Rns --noconfirm "${rm[@]}"
}

module_desktop() {
  log "Configurando escritorio..."
  pkg_install noto-fonts noto-fonts-cjk noto-fonts-emoji ttf-jetbrains-mono-nerd ttf-roboto \
    gst-plugins-good gst-plugins-bad gst-plugins-ugly gst-libav ffmpeg xdg-desktop-portal-gnome 7zip unrar
  _desktop_browsers
  _desktop_gnome
  _desktop_debloat

  if [[ "$BLUETOOTH" == 1 ]]; then
    pkg_install bluez bluez-utils
    enable_service bluetooth.service
  fi
  if [[ "$PRINTING" == 1 ]]; then
    pkg_install cups system-config-printer avahi nss-mdns
    enable_service cups.socket
    enable_service avahi-daemon.service
  fi
  return 0
}
