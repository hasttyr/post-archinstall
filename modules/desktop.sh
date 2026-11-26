# Desktop module: fonts, codecs, portals and optional bluetooth/printing/flatpak.
# Sourced by install.sh; entry point is module_desktop.

module_desktop() {
  log "Configurando escritorio..."
  pkg_install noto-fonts noto-fonts-cjk noto-fonts-emoji ttf-agave-nerd \
    gst-plugins-good gst-plugins-bad gst-plugins-ugly gst-libav ffmpeg xdg-desktop-portal-gnome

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
