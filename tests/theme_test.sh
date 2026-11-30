# shellcheck disable=SC1091
source modules/theme.sh

_th_setup() {
  DRY_RUN=1; PACMAN_INSTALLED_CMD="printf ''"; SUDO=sudo
  ROOT=$(mktemp -d); HOME=$(mktemp -d); NOTES=(); ACCENT=blue
  sudo() { "$@"; }
  _has_yay() { return 0; }
  _theme_clone_tag() { :; }
  _extension_installed() { return 1; }
  _firefox_profile_exists() { return 1; }
}
_th_run() { "$1" > "$ROOT/out" 2>&1; out=$(cat "$ROOT/out"); }

test_theme_commands() {
  _th_setup; ACCENT=slate; _th_run module_theme
  assert_contains "$out" "git clone --depth 1 --branch 2026-09-10 https://github.com/vinceliuice/MacTahoe-gtk-theme"
  assert_contains "$out" "git clone --depth 1 --branch 2026-09-10 https://github.com/vinceliuice/MacTahoe-icon-theme"
  assert_contains "$out" "./install.sh -c dark -o normal -b -l --round --shell -i arch -normal"
  assert_contains "$out" "./install.sh -t grey"
  assert_contains "$out" "DRY: gsettings set org.gnome.desktop.interface gtk-theme MacTahoe-Dark"
  assert_contains "$out" "DRY: gsettings set org.gnome.shell.extensions.user-theme name MacTahoe-Dark"
  assert_contains "$out" "DRY: gsettings set org.gnome.desktop.interface icon-theme MacTahoe-grey-dark"
  assert_contains "$out" "DRY: gsettings set org.gnome.desktop.interface cursor-theme MacTahoe-dark"
  assert_contains "$out" "gnome-extensions enable user-theme@gnome-shell-extensions.gcampax.github.com"
  assert_contains "$out" "gnome-extensions enable dash-to-dock@micxgx.gmail.com"
  assert_contains "$out" "gnome-extensions enable blur-my-shell@aunetx"
  assert_contains "$out" "./tweaks.sh -d"
  assert_not_contains "$out" "apple"; assert_not_contains "$out" "sudo env"
}
test_theme_clone_reused_when_tag_matches() {
  _th_setup; _theme_clone_tag() { echo 2026-09-10; }; _th_run module_theme
  assert_not_contains "$out" "git clone"
}
test_theme_reclones_on_other_tag() {
  _th_setup; _theme_clone_tag() { echo 2025-01-01; }; _th_run module_theme
  assert_contains "$out" "rm -rf $HOME/.cache/arch-postinstall/MacTahoe-gtk-theme"
  assert_contains "$out" "git clone --depth 1 --branch 2026-09-10"
}
test_theme_extensions_skip_installed() {
  _th_setup; _extension_installed() { return 0; }; _th_run module_theme
  assert_not_contains "$out" "gnome-shell-extension-dash-to-dock"
  _extension_installed() { return 1; }; _th_run module_theme
  assert_contains "$out" "gnome-shell-extension-dash-to-dock"
  assert_contains "$out" "gnome-shell-extension-blur-my-shell"
}
test_theme_firefox_only_with_profile() {
  _th_setup; _th_run module_theme
  assert_not_contains "$out" "tweaks.sh -f"; assert_contains "${NOTES[*]}" "Firefox"
  NOTES=(); _firefox_profile_exists() { return 0; }; _th_run module_theme
  assert_contains "$out" "./tweaks.sh -f default"
}
test_theme_install_failure_stops() {
  _th_setup; DRY_RUN=0; _theme_clone_tag() { echo 2026-09-10; }
  run() { [[ "$*" != *"install.sh -c dark"* ]]; }; pkg_install() { :; }; aur_install() { :; }
  module_theme > /dev/null 2>&1 && fail "expected non-zero"
  return 0
}
test_theme_clone_failure_stops() {
  _th_setup; DRY_RUN=0; : > "$ROOT/calls"
  run() { echo "$*" >> "$ROOT/calls"; [[ "$*" != "git clone"* ]]; }; pkg_install() { :; }
  module_theme > /dev/null 2>&1 && fail "expected non-zero"
  assert_not_contains "$(cat "$ROOT/calls")" "install.sh"
}
test_theme_soft_steps_dont_fail() {
  _th_setup; DRY_RUN=0; _theme_clone_tag() { echo 2026-09-10; }; FAILED_CMD=""
  pkg_install() { :; }; aur_install() { :; }; gsettings() { :; }; env() { [[ "$*" != *tweaks.sh* ]]; }
  gnome-extensions() { return 1; }
  module_theme > /dev/null 2>&1 || fail "rc"
  assert_eq "" "$FAILED_CMD"
}
test_theme_notes_logout() { _th_setup; _th_run module_theme; assert_contains "${NOTES[*]}" "sesión"; }
_th_font_setup() {
  _th_setup; DRY_RUN=0; pkg_install() { :; }; mkinitcpio() { echo "mkinitcpio $*" >> "$ROOT/calls"; }
  mkdir -p "$ROOT/etc"; printf 'KEYMAP=us\nFONT=default8x16' > "$ROOT/etc/vconsole.conf"
  echo "HOOKS=(base udev kms keyboard keymap consolefont block encrypt filesystems)" > "$ROOT/etc/mkinitcpio.conf"
}
test_theme_console_font_hidpi() {
  _th_font_setup; _screen_height() { echo 1800; }
  _theme_console_font > /dev/null 2>&1 || fail "rc"
  assert_eq $'KEYMAP=us\nFONT=ter-v32b' "$(cat "$ROOT/etc/vconsole.conf")"
  assert_eq "mkinitcpio -P" "$(cat "$ROOT/calls")"
  : > "$ROOT/calls"; _theme_console_font > /dev/null 2>&1 || fail "rc rerun"
  assert_eq "" "$(cat "$ROOT/calls")"
}
test_theme_console_font_sizes() {
  _th_font_setup; printf 'KEYMAP=us' > "$ROOT/etc/vconsole.conf"; _screen_height() { echo 1080; }
  _theme_console_font > /dev/null 2>&1 || fail "rc"
  assert_eq $'KEYMAP=us\nFONT=ter-v24b' "$(cat "$ROOT/etc/vconsole.conf")"
  _th_font_setup; _screen_height() { :; }; _theme_console_font > /dev/null 2>&1 || fail "rc low"
  assert_eq $'KEYMAP=us\nFONT=default8x16' "$(cat "$ROOT/etc/vconsole.conf")"
}
test_theme_console_font_no_hook() {
  _th_font_setup; _screen_height() { echo 1800; }; echo "HOOKS=(base systemd block)" > "$ROOT/etc/mkinitcpio.conf"
  _theme_console_font > /dev/null 2>&1 || fail "rc"
  assert_eq "" "$(cat "$ROOT/calls" 2> /dev/null)"; assert_contains "${NOTES[*]}" "consolefont"
}
test_theme_loglevel() {
  _th_setup; add_kernel_param() { echo "PARAM $1"; }; _th_run module_theme
  assert_contains "$out" "PARAM loglevel=3"
}
