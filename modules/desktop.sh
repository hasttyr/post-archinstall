# Desktop module: fonts, codecs, portals and optional bluetooth/printing/flatpak.
# Sourced by install.sh; entry point is module_desktop.

# _firefox_lang: langpack suffix for $LANG; other Spanish variants fall back to es-mx.
_firefox_lang() {
  case "${LANG%%.*}" in
    es_AR) echo es-ar ;; es_CL) echo es-cl ;; es_ES) echo es-es ;; *) echo es-mx ;;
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
  fi
  aur_install google-chrome
  [[ "${BRAVE:-0}" == 1 ]] && aur_install brave-bin
  return 0
}

module_desktop() {
  log "Configurando escritorio..."
  pkg_install noto-fonts noto-fonts-cjk noto-fonts-emoji ttf-agave-nerd \
    gst-plugins-good gst-plugins-bad gst-plugins-ugly gst-libav ffmpeg xdg-desktop-portal-gnome
  _desktop_browsers

  if [[ "$BLUETOOTH" == 1 ]]; then
    pkg_install bluez bluez-utils
    enable_service bluetooth.service
  fi
  if [[ "$PRINTING" == 1 ]]; then
    pkg_install cups system-config-printer avahi nss-mdns
    enable_service cups.socket
    enable_service avahi-daemon.service
  fi
  if [[ "$FLATPAK" == 1 ]]; then
    pkg_install flatpak
    run $SUDO flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
  fi
  return 0
}
