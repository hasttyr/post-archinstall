# Theme module: MacTahoe GTK, icons and cursor, plus the GNOME extensions they need.
# Sourced by install.sh; entry point is module_theme.
# @order 60
# @menu Tema MacTahoe
# @deps base

_THEME_TAG=2026-09-10
_THEME_GTK_URL=https://github.com/vinceliuice/MacTahoe-gtk-theme
_THEME_ICON_URL=https://github.com/vinceliuice/MacTahoe-icon-theme
_THEME_GTK_NAME=MacTahoe-Dark
_THEME_CURSOR=MacTahoe-dark
# Liquid-glass look: translucent + blur, rounded maximized windows. Arch logo, no Apple branding.
# The author's parser loops over every remaining argument after --shell, so it must stay last.
_THEME_GTK_FLAGS=(-c dark -o normal -b -l --round --shell -i arch -normal)
_THEME_USER_THEME=user-theme@gnome-shell-extensions.gcampax.github.com

# State queries (test seams).
_theme_clone_tag() { git -C "$1" describe --tags --exact-match 2> /dev/null; }
_extension_installed() { gnome-extensions info "$1" > /dev/null 2>&1; }
_firefox_profile_exists() {
  compgen -G "$HOME/.mozilla/firefox/*.default*" > /dev/null ||
    compgen -G "$HOME/.config/mozilla/firefox/*.default*" > /dev/null
}

# _theme_fetch <url> <dir>: shallow clone at the pinned tag, reusing a clone already on it.
_theme_fetch() {
  [[ "$(_theme_clone_tag "$2")" == "$_THEME_TAG" ]] && return 0
  run rm -rf "$2" || return 1
  run git clone --depth 1 --branch "$_THEME_TAG" "$1" "$2"
}

_theme_extensions() {
  local uuid pkg
  for uuid in dash-to-dock@micxgx.gmail.com blur-my-shell@aunetx; do
    _extension_installed "$uuid" && continue
    pkg=gnome-shell-extension-${uuid%%@*}
    aur_install "$pkg" || return 1
  done
  for uuid in "$_THEME_USER_THEME" dash-to-dock@micxgx.gmail.com blur-my-shell@aunetx; do
    soft_run gnome-extensions enable "$uuid"
  done
}

# State query (test seam): tallest display mode height in pixels, empty if unknown.
_screen_height() { cat "$ROOT"/sys/class/drm/*/modes 2> /dev/null | cut -dx -f2 | tr -dc '0-9\n' | sort -n | tail -1; }

# _theme_console_font: large Terminus font on the console and the initramfs LUKS prompt (HiDPI).
_theme_console_font() {
  local conf="$ROOT/etc/vconsole.conf" h font cur new
  h=$(_screen_height)
  if ((${h:-0} >= 1440)); then font=ter-v32b; elif ((${h:-0} >= 1080)); then font=ter-v24b; else return 0; fi
  pkg_install terminus-font || return 1
  cur=$(_current "$conf" sudo) || return 1
  if grep -q '^FONT=' <<< "$cur"; then
    # shellcheck disable=SC2001 # multiline: only the FONT= line
    new=$(sed "s/^FONT=.*/FONT=$font/" <<< "$cur")
  else
    new="${cur:+$cur$'\n'}FONT=$font"
  fi
  [[ "$new" == "$cur" ]] && return 0
  _store "$conf" "$new" sudo || return 1
  if grep -qE '^HOOKS=.*[( ](consolefont|sd-vconsole)[ )]' "$ROOT/etc/mkinitcpio.conf" 2> /dev/null; then
    run $SUDO mkinitcpio -P || return 1
  else
    note "Añade consolefont (o sd-vconsole) a HOOKS de /etc/mkinitcpio.conf para ver la fuente al pedir la contraseña"
  fi
}

module_theme() {
  local cache="$HOME/.cache/arch-postinstall" gtk icons
  gtk="$cache/MacTahoe-gtk-theme" icons="$cache/MacTahoe-icon-theme"
  log "Configurando tema MacTahoe..."
  pkg_install git sassc glib2 libxml2 gnome-shell-extensions || return 1
  _theme_fetch "$_THEME_GTK_URL" "$gtk" || return 1
  _theme_fetch "$_THEME_ICON_URL" "$icons" || return 1

  # The author's scripts refuse sudo and install per user.
  run env -C "$gtk" ./install.sh "${_THEME_GTK_FLAGS[@]}" || return 1
  run env -C "$icons" ./install.sh -t "$(accent_icon)" || return 1
  _theme_extensions || return 1
  _theme_console_font || return 1
  add_kernel_param loglevel=3  # hide kernel warnings on the LUKS prompt

  run gsettings set org.gnome.desktop.interface gtk-theme "$_THEME_GTK_NAME"
  # The user-theme schema exists only once the extension is installed and loaded.
  soft_run gsettings set org.gnome.shell.extensions.user-theme name "$_THEME_GTK_NAME"
  run gsettings set org.gnome.desktop.interface icon-theme "MacTahoe-$(accent_icon)-dark"
  run gsettings set org.gnome.desktop.interface cursor-theme "$_THEME_CURSOR"

  soft_run env -C "$gtk" ./tweaks.sh -d
  if _firefox_profile_exists; then
    soft_run env -C "$gtk" ./tweaks.sh -f default
  else
    note "Abre Firefox una vez, ciérralo y ejecuta ./install.sh --only theme para aplicarle el tema"
  fi

  note "Cierra sesión para que GNOME cargue las extensiones y el tema del panel"
  note "Chrome: Ajustes → Aspecto → Tema GTK y activa 'Usar la barra de título y los bordes del sistema'"
  return 0
}
