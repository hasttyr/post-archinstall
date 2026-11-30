# shellcheck disable=SC1091
source lib/detect.sh
source modules/desktop.sh
source modules/gaming.sh

_dg_setup() {
  DRY_RUN=1; PACMAN_INSTALLED_CMD="printf ''"; SUDO=sudo
  ROOT=$(mktemp -d); NOTES=()
  CPU=amd GPU=amd LAPTOP=0 FS=btrfs BOOTLOADER=systemd-boot ENCRYPTED=0 KERNELS=linux-zen
  BLUETOOTH=0 PRINTING=0 GAMING_LAUNCHERS="" SCX=0
  systemctl() { return 1; }
  sudo() { "$@"; }
  _pkg_exists() { return 0; }
  _ntsync_available() { return 1; }
  _group_exists() { return 0; }
  _mutter_keys() { echo "experimental-features"; }
  _mutter_features() { echo "@as []"; }
  _user_unit_active() { return 0; }
  _has_yay() { return 0; }
}
# Run the module with output (stdout+stderr) in $out and NOTES kept in this shell.
_dg_run() { "$1" > "$ROOT/out" 2>&1; out=$(cat "$ROOT/out"); }

test_desktop_no_flatpak() { _dg_setup; _dg_run module_desktop; assert_not_contains "$out" "flatpak"; }
test_desktop_fonts() { _dg_setup; _dg_run module_desktop; assert_contains "$out" "ttf-jetbrains-mono-nerd"; assert_contains "$out" "xdg-desktop-portal-gnome"; }
test_desktop_bluetooth() {
  _dg_setup; BLUETOOTH=1; _dg_run module_desktop
  assert_contains "$out" "bluez-utils"; assert_contains "$out" "systemctl enable --now bluetooth.service"
  BLUETOOTH=0; _dg_run module_desktop; assert_not_contains "$out" "bluez"
}
test_desktop_printing() {
  _dg_setup; PRINTING=1; _dg_run module_desktop
  assert_contains "$out" "system-config-printer"; assert_contains "$out" "nss-mdns"
  assert_contains "$out" "enable --now cups.socket"; assert_contains "$out" "enable --now avahi-daemon.service"
}
test_desktop_browsers() {
  _dg_setup; LANG=es_CO.UTF-8; _dg_run module_desktop
  assert_contains "$out" "firefox firefox-i18n-es-mx"
  assert_contains "$out" "DRY: write $ROOT/etc/firefox/policies/policies.json"
  assert_contains "$out" "google-chrome"; assert_not_contains "$out" "brave"
  BRAVE=1 LANG=es_ES.UTF-8; _dg_run module_desktop
  assert_contains "$out" "firefox-i18n-es-es"; assert_contains "$out" "brave-bin"
}
test_desktop_firefox_policy_content() {
  _dg_setup; DRY_RUN=0; LANG=es_AR.UTF-8; SUDO=""
  pkg_install() { :; }; aur_install() { :; }
  _desktop_browsers > /dev/null 2>&1
  assert_eq '["es-AR"]' "$(jq -c .policies.RequestedLocales "$ROOT/etc/firefox/policies/policies.json")"
}
test_desktop_firefox_policy_kept() {
  _dg_setup; mkdir -p "$ROOT/etc/firefox/policies"; echo '{}' > "$ROOT/etc/firefox/policies/policies.json"
  _dg_run module_desktop; assert_not_contains "$out" "policies.json"
}
test_desktop_gnome_settings() {
  _dg_setup; ACCENT=purple; _dg_run module_desktop
  assert_contains "$out" "ttf-roboto"
  assert_contains "$out" "DRY: gsettings set org.gnome.desktop.peripherals.touchpad tap-to-click true"
  assert_contains "$out" "DRY: gsettings set org.gnome.settings-daemon.plugins.color night-light-enabled true"
  assert_contains "$out" "DRY: gsettings set org.gnome.settings-daemon.plugins.color night-light-schedule-automatic true"
  assert_contains "$out" "DRY: gsettings set org.gnome.desktop.wm.preferences button-layout close,minimize,maximize:appmenu"
  assert_contains "$out" "DRY: gsettings set org.gnome.desktop.interface color-scheme prefer-dark"
  assert_contains "$out" "DRY: gsettings set org.gnome.desktop.interface accent-color purple"
  assert_contains "$out" "DRY: gsettings set org.gnome.desktop.interface font-name Roboto 11"
  assert_contains "$out" "DRY: gsettings set org.gnome.desktop.interface document-font-name Roboto 12"
}
test_gaming_packages_and_aur() {
  _dg_setup; _dg_run module_gaming
  assert_contains "$out" "lib32-mangohud"; assert_contains "$out" "gamescope"
  assert_contains "$out" "protonup-qt"; assert_contains "$out" "xpadneo-dkms"; assert_contains "$out" "steam-devices"
  assert_contains "$out" "yay -S"
  assert_contains "$(printf '%s\n' "${NOTES[@]}")" "anticheat"
}
test_gaming_steam_devices_missing() {
  _dg_setup; _pkg_exists() { return 1; }; _dg_run module_gaming
  assert_not_contains "$out" "steam-devices"
}
test_gaming_gamemode_group() {
  _dg_setup; run() { echo "RUN: $*"; }; DRY_RUN=0; USER=nosuchuser_x; id() { echo "wheel"; }
  _dg_run module_gaming; assert_contains "$out" "RUN: sudo usermod -aG gamemode nosuchuser_x"
  _group_exists() { return 1; }; _dg_run module_gaming; assert_not_contains "$out" "usermod -aG gamemode"
  DRY_RUN=1; _group_exists() { return 0; }; _dg_run module_gaming
  assert_not_contains "$out" "usermod -aG gamemode"; assert_contains "$out" "dry-run"
}
test_gaming_sysctl_value() {
  _dg_setup; DRY_RUN=0; SUDO=""; mkdir -p "$ROOT/etc/sysctl.d"
  run() { echo "RUN: $*"; }
  _dg_run module_gaming
  assert_eq "vm.max_map_count = 2147483642" "$(cat "$ROOT/etc/sysctl.d/80-gaming.conf")"
  assert_contains "$out" "RUN: sysctl --system"
  _dg_setup; _dg_run module_gaming; assert_contains "$out" "80-gaming.conf"
}
test_gaming_ntsync() {
  _dg_setup; _dg_run module_gaming; assert_not_contains "$out" "ntsync"
  _ntsync_available() { return 0; }; _dg_run module_gaming
  assert_contains "$out" "DRY: write $ROOT/etc/modules-load.d/ntsync.conf"; assert_contains "$out" "modprobe ntsync"
}
test_gaming_no_launchers_default() { _dg_setup; _dg_run module_gaming; assert_not_contains "$out" "lutris"; assert_not_contains "$out" "heroic"; }
test_gaming_launchers() {
  _dg_setup; GAMING_LAUNCHERS="lutris"; _dg_run module_gaming
  assert_contains "$out" "lutris"; assert_not_contains "$out" "heroic"
  GAMING_LAUNCHERS="heroic"; _dg_run module_gaming
  assert_contains "$out" "heroic-games-launcher-bin"; assert_not_contains "$out" "lutris"
  GAMING_LAUNCHERS="lutris heroic"; _dg_run module_gaming
  assert_contains "$out" "lutris"; assert_contains "$out" "heroic-games-launcher-bin"
}
test_gaming_scx() {
  _dg_setup; SCX=1; DRY_RUN=0; SUDO=""; mkdir -p "$ROOT/etc"
  run() { echo "RUN: $*"; }
  _dg_run module_gaming
  assert_contains "$out" "scx-scheds"; assert_contains "$out" "scx_loader.service"
  assert_eq $'default_sched = "scx_lavd"\ndefault_mode = "Auto"' "$(cat "$ROOT/etc/scx_loader.toml")"
  _dg_setup; _dg_run module_gaming; assert_not_contains "$out" "scx"
}
test_gaming_vrr_merge() {
  _dg_setup; _mutter_features() { echo "['x11-randr-fractional-scaling']"; }
  _dg_run module_gaming
  assert_contains "$out" "DRY: gsettings set org.gnome.mutter experimental-features ['x11-randr-fractional-scaling', 'variable-refresh-rate', 'scale-monitor-framebuffer']"
  assert_not_contains "$out" "sudo gsettings"
}
test_gaming_vrr_partial_and_complete() {
  _dg_setup; _mutter_features() { echo "['scale-monitor-framebuffer', 'foo']"; }
  _dg_run module_gaming
  assert_contains "$out" "['scale-monitor-framebuffer', 'foo', 'variable-refresh-rate']"
  _mutter_features() { echo "['variable-refresh-rate', 'scale-monitor-framebuffer']"; }
  _dg_run module_gaming; assert_not_contains "$out" "gsettings"
  _mutter_features() { echo "@as []"; }; _dg_run module_gaming
  assert_contains "$out" "['variable-refresh-rate', 'scale-monitor-framebuffer']"
}
test_gaming_vrr_key_missing() {
  _dg_setup; _mutter_keys() { echo "other-key"; }
  _dg_run module_gaming; assert_not_contains "$out" "gsettings"
  assert_contains "$(printf '%s\n' "${NOTES[@]}")" "VRR/escalado: actívalos en Configuración → Pantallas"
}
test_gaming_pipewire() {
  _dg_setup; _dg_run module_gaming; assert_not_contains "$out" "wireplumber"
  _user_unit_active() { [[ $1 != wireplumber ]]; }; _dg_run module_gaming
  assert_contains "$out" "wireplumber"; assert_contains "$out" "systemctl --user enable --now wireplumber"
  assert_not_contains "$out" "enable --now pipewire-pulse"
}
test_gaming_headers_before_xpadneo() {
  _dg_setup; _dg_run module_gaming
  [[ "$out" == *"linux-zen-headers"*"xpadneo-dkms"* ]] || fail "headers must precede xpadneo-dkms"
  MODULES="base gaming"; _dg_run module_gaming
  [[ "$out" == *"linux-lts-headers"*"xpadneo-dkms"* ]] || fail "lts headers must precede xpadneo-dkms"
}
test_desktop_browsers_lang_unset() {
  _dg_setup; unset LANG; set -u; _dg_run module_desktop; set +u
  assert_contains "$out" "firefox-i18n-es-mx"
}
test_desktop_firefox_policy_kept_notes() {
  _dg_setup; mkdir -p "$ROOT/etc/firefox/policies"; echo '{}' > "$ROOT/etc/firefox/policies/policies.json"
  _dg_run module_desktop; assert_contains "${NOTES[*]}" "RequestedLocales"
}
test_desktop_removes_unused_gnome_pkgs() {
  _dg_setup; PACMAN_INSTALLED_CMD="printf 'flatpak\nmalcontent\ngnome-software\nepiphany\ngnome-tour\ntecla\n'"; _flatpak_apps() { :; }
  _dg_run module_desktop
  assert_contains "$out" "DRY: sudo pacman -Rns --noconfirm malcontent gnome-software epiphany gnome-tour flatpak"
  assert_not_contains "$out" "tecla"
}
test_desktop_keeps_flatpak_with_apps() {
  _dg_setup; PACMAN_INSTALLED_CMD="printf 'malcontent\nflatpak\n'"; _flatpak_apps() { echo org.x.App; }
  _dg_run module_desktop
  assert_contains "$out" "DRY: sudo pacman -Rns --noconfirm malcontent"
  assert_not_contains "$out" "malcontent flatpak"
  assert_contains "${NOTES[*]}" "flatpak"
}
test_desktop_nothing_to_remove() {
  _dg_setup; _flatpak_apps() { :; }; _dg_run module_desktop; assert_not_contains "$out" "pacman -R"
}
test_desktop_archives() { _dg_setup; _dg_run module_desktop; assert_contains "$out" "7zip unrar"; }
