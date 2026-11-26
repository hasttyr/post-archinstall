# Tema MacTahoe, ajustes de GNOME y VS Code — plan de implementación

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Nuevo módulo `theme` (MacTahoe GTK/iconos/cursor + extensiones), ajustes de GNOME en `desktop`, y VS Code configurado desde `claude-setup` con copia vendorizada.

**Architecture:** Bash + whiptail, mismos patrones del repo: `run`/`write_file`/`pkg_install`/`aur_install`, `$ROOT`, `DRY_RUN`, seams de estado sobreescribibles en tests. `theme` es un módulo propio en `ALL_MODULES` tras `desktop`; nuevas claves `ACCENT` y `CLAUDE_SETUP_DIR` en `hosts/*.conf`.

**Tech Stack:** bash, whiptail, gsettings, gnome-extensions, git, sassc, yay.

**Spec:** `docs/superpowers/specs/2026-11-26-theme-vscode-gnome-design.md`

## Global Constraints

- Código, nombres y comentarios en inglés; mensajes al usuario (`log`/`warn`/`note`) en español, como el resto del repo.
- Nunca logos de Apple: `--shell -i arch -normal`. Sin wallpapers. Sin tema GDM. Sin Flatpak.
- Tags fijos: `MacTahoe-gtk-theme` `2026-09-10`, `MacTahoe-icon-theme` `2026-09-10`.
- Tema GTK: `./install.sh -c dark -o normal -b -l --shell -i arch -normal` (sin `-f`, sin `-HD`, nunca con sudo).
- Iconos: `./install.sh -t <icon>`; acento→icono: `blue purple pink red orange yellow green` iguales, `slate`→`grey`. `ACCENT` válidos: `blue purple pink red orange yellow green slate`; por defecto `blue`.
- `button-layout` = `'close,minimize,maximize:appmenu'`; fuentes `'Roboto 11'` / `'Roboto 12'`.
- VS Code: origen `${CLAUDE_SETUP_DIR:-$HOME/Proyectos/claude-setup}/config/vscode` si existe, si no `files/vscode`. `settings.json` solo se copia si no existe el destino. No se clona `claude-setup`. No se toca `claude-setup`.
- Pasos "blandos" (extensiones VS Code, `tweaks.sh`, `gnome-extensions enable`) avisan pero no dejan `FAILED_CMD` (si no, `run_modules` mata el script).
- DRY_RUN=1 no clona, no escribe, no ejecuta nada externo.
- Tests: `bash tests/run.sh` → todo PASS; `bash -n` limpio en cada archivo tocado.
- Sin commits salvo que el usuario lo pida (preferencia global); cada tarea deja su paso de commit pero el controlador solo lo ejecuta con permiso.

## Review Focus

1. Un `hosts/*.conf` antiguo sin `ACCENT`/`CLAUDE_SETUP_DIR` → funciona con `blue` y la ruta por defecto, sin error de `set -u`. (Task 1)
2. `ACCENT` inválido en el `.conf` (p. ej. `teal`) → aviso y se usa `blue`. (Task 1)
3. `extensions.txt` con líneas vacías, comentarios `#` o finales CRLF → se ignoran / se limpian. (Task 3)
4. Clon en caché existente con otro tag (o corrupto) → se vuelve a clonar en el tag fijo. (Task 4)
5. Sin perfil de Firefox o sin red: `tweaks.sh -f` se omite con nota; fallo de `git clone`/`install.sh` → el módulo devuelve 1 con mensaje claro. (Task 4)

---

### Task 1: Infra: `soft_run`, claves `ACCENT`/`CLAUDE_SETUP_DIR`, módulo `theme` en el menú

**Files:**
- Modify: `lib/common.sh` (añadir `soft_run`, `accent_value`)
- Modify: `install.sh` (`ALL_MODULES`, `CONF_KEYS`, `defaults_from_detection`, `show_menu`)
- Modify: `hosts/<host>.conf` (añadir `theme` a `MODULES`, `ACCENT="blue"`)
- Modify: `README.md` (lista de módulos, línea `--only`)
- Test: `tests/common_test.sh`, `tests/install_test.sh`

**Interfaces:**
- Produces:
  - `soft_run <cmd...>`: como `run`, pero en fallo deja `FAILED_CMD` como estaba, emite `warn` y devuelve 0.
  - `accent_value`: imprime `$ACCENT` si es válido, si no `warn` + `blue`. Lo usan Task 2 y Task 4.
  - `accent_icon`: imprime la variante de icono para `accent_value` (`slate`→`grey`).
  - `ALL_MODULES=(base snapshots gpu laptop desktop theme shell gaming dev)`.

- [ ] **Step 1: Tests que fallan**

```bash
# tests/common_test.sh
test_soft_run_keeps_failed_cmd() {
  DRY_RUN=0; FAILED_CMD="prev"; out=$(soft_run false 2>&1; echo "rc=$? f=$FAILED_CMD")
  assert_contains "$out" "rc=0 f=prev"; assert_contains "$out" "WARN"
}
test_accent_value() {
  ACCENT=green; assert_eq green "$(accent_value)"
  unset ACCENT; assert_eq blue "$(accent_value)"
  ACCENT=teal; assert_eq blue "$(accent_value 2> /dev/null)"
  ACCENT=slate; assert_eq grey "$(accent_icon)"
}
# tests/install_test.sh
test_defaults_include_theme_and_accent() {
  source install.sh; detect_laptop() { echo 1; }; detect_fs() { echo btrfs; }
  detect_gpu() { echo hybrid-amd-nvidia; }
  defaults_from_detection
  assert_eq "base snapshots gpu laptop desktop theme shell gaming dev" "$MODULES"
  assert_eq "blue" "$ACCENT"
}
test_save_conf_has_accent() {
  source install.sh; ACCENT=pink; f=$(mktemp); save_conf "$f"
  assert_contains "$(cat "$f")" 'ACCENT="pink"'; rm -f "$f"
}
```
Actualiza `test_defaults_laptop_btrfs_keeps_all` al nuevo orden con `theme`.

- [ ] **Step 2:** `bash tests/run.sh` → FAIL en los tests nuevos.
- [ ] **Step 3: Implementar**
  - `soft_run` y `accent_value`/`accent_icon` en `lib/common.sh`.
  - `install.sh`: añadir `theme` a `ALL_MODULES`; `ACCENT CLAUDE_SETUP_DIR` a `CONF_KEYS`; `ACCENT=blue` en `defaults_from_detection`.
  - `show_menu`: entrada `theme "Tema MacTahoe"` en el checklist tras `desktop`; tras "Opcionales", `whiptail --radiolist` "Color de acento" con los 8 valores y el actual (`${ACCENT:-blue}`) en ON.
  - `save_conf` con `CLAUDE_SETUP_DIR` vacío escribe `CLAUDE_SETUP_DIR=""`; quien lo consuma usa `${CLAUDE_SETUP_DIR:-$HOME/Proyectos/claude-setup}`.
  - `hosts/<host>.conf`: `MODULES="base snapshots gpu laptop desktop theme shell gaming dev"`, `ACCENT="blue"`.
  - README: módulo `theme` en la lista y en `--only`.
- [ ] **Step 4:** `bash tests/run.sh` → todo PASS; `bash -n install.sh lib/common.sh`.
- [ ] **Step 5: Commit** `feat: add theme module slot, accent choice and soft_run`

### Task 2: `desktop`: ajustes de GNOME

**Files:**
- Modify: `modules/desktop.sh`
- Modify: `README.md` (línea de `desktop`)
- Test: `tests/desktop_gaming_test.sh`

**Interfaces:**
- Consumes: `accent_value` (Task 1).
- Produces: `_desktop_gnome` (llamada desde `module_desktop`).

- [ ] **Step 1: Test que falla**

```bash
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
```
- [ ] **Step 2:** FAIL.
- [ ] **Step 3:** `_desktop_gnome` con `run gsettings set …` (valores de Global Constraints); `ttf-roboto` en el `pkg_install` de fuentes.
- [ ] **Step 4:** PASS + `bash -n modules/desktop.sh`.
- [ ] **Step 5: Commit** `feat(desktop): apply GNOME preferences`

### Task 3: `dev`: VS Code desde `claude-setup` o copia vendorizada

**Files:**
- Create: `files/vscode/extensions.txt`, `files/vscode/settings.json` (copia de `~/Proyectos/claude-setup/config/vscode/`)
- Modify: `modules/dev.sh`
- Modify: `README.md` (comando `cp` para refrescar la copia; línea de `dev`)
- Test: `tests/dev_test.sh`

**Interfaces:**
- Consumes: `soft_run` (Task 1), `set_vscode_font`, `is_installed`.
- Produces:
  - `_vscode_src`: imprime el directorio origen.
  - `_vscode_installed_exts` (seam): `code --list-extensions` en minúsculas.
  - `_dev_vscode <settings.json destino>`.

- [ ] **Step 1: Tests que fallan**

```bash
test_dev_vscode_src_prefers_claude_setup() {
  _dev_setup; CLAUDE_SETUP_DIR=$(mktemp -d); mkdir -p "$CLAUDE_SETUP_DIR/config/vscode"
  assert_eq "$CLAUDE_SETUP_DIR/config/vscode" "$(_vscode_src)"
  CLAUDE_SETUP_DIR=/nonexistent; assert_contains "$(_vscode_src)" "files/vscode"
}
test_dev_vscode_extensions() {
  _dev_setup; src=$(mktemp -d); CLAUDE_SETUP_DIR=$src; mkdir -p "$src/config/vscode"
  printf 'a.one\r\n\n# c\nB.Two\n' > "$src/config/vscode/extensions.txt"; echo '{}' > "$src/config/vscode/settings.json"
  _vscode_installed_exts() { echo b.two; }
  _dev_run module_dev
  assert_contains "$out" "DRY: code --install-extension a.one"
  assert_not_contains "$out" "install-extension B.Two"; assert_not_contains "$out" "# c"
}
test_dev_vscode_settings_copied_only_when_absent() {
  _dev_setup; DRY_RUN=0; src=$(mktemp -d)/config/vscode; mkdir -p "$src"; CLAUDE_SETUP_DIR=${src%/config/vscode}
  : > "$src/extensions.txt"; echo '{"x":1}' > "$src/settings.json"
  code() { :; }; dst="$HOME/c/settings.json"
  _dev_vscode "$dst" > /dev/null 2>&1; assert_eq '{"x":1}' "$(cat "$dst")"
  echo mine > "$dst"; _dev_vscode "$dst" > /dev/null 2>&1; assert_eq mine "$(cat "$dst")"
  assert_contains "${NOTES[*]}" "settings.json"
}
test_vendored_vscode_files_present() {
  [[ -s files/vscode/extensions.txt && -s files/vscode/settings.json ]] || fail missing
}
```
`_dev_setup` añade `_vscode_installed_exts() { :; }`. Actualiza `test_dev_vscode_oss_kept` / `test_dev_packages_and_config` si cambian rutas.

- [ ] **Step 2:** FAIL.
- [ ] **Step 3: Implementar**
  - `_vscode_src` con `${CLAUDE_SETUP_DIR:-$HOME/Proyectos/claude-setup}/config/vscode`, si no `$INSTALL_DIR`-relativo `files/vscode` (resolver como `_SHELL_FILES_DIR` en `modules/shell.sh`).
  - `_dev_vscode <dst>`: por cada línea (quitar `\r`, saltar vacías y `#`), si no está en `_vscode_installed_exts` (comparación en minúsculas) → `soft_run code --install-extension <id>`; luego copiar `settings.json` con `write_file` si `<dst>` no existe, si no `note "Ya tienes $dst: revisa a mano los ajustes de $src/settings.json"`.
  - `module_dev`: llamar `_dev_vscode <ruta>` antes de `set_vscode_font <ruta>`, en las dos ramas (`Code - OSS` / `Code`).
  - Copiar los dos archivos de `claude-setup` a `files/vscode/` tal cual.
- [ ] **Step 4:** PASS + `bash -n modules/dev.sh`.
- [ ] **Step 5: Commit** `feat(dev): install VS Code extensions and settings from claude-setup`

### Task 4: módulo `theme`

**Files:**
- Create: `modules/theme.sh`
- Create: `tests/theme_test.sh`
- Modify: `README.md` (sección `theme`, nota de cierre de sesión)

**Interfaces:**
- Consumes: `soft_run`, `accent_value`, `accent_icon` (Task 1); `pkg_install`, `aur_install`, `run`, `note`.
- Produces: `module_theme`. Seams: `_theme_clone_tag <dir>` (imprime el tag actual del clon o nada), `_extension_installed <uuid>`, `_firefox_profile_exists`.

- [ ] **Step 0: Descubrir nombres reales (sin tocar el sistema)**
  En el scratchpad: clonar ambos repos en `2026-09-10`; ejecutar `./install.sh -c dark -o normal -b -d <tmp>/themes` (sin `-l`, sin `--shell`) y `./install.sh -t blue -d <tmp>/icons`. Anotar en constantes del módulo: nombre del tema GTK resultante, nombres de iconos (`MacTahoe-blue-dark`?) y que `MacTahoe-dark/cursors` existe. Confirmar también: paquete que trae `glib-compile-resources` (`pacman -F`), que `--shell -i arch -normal` se acepta en una llamada (`./install.sh --help` / leer el parser), UUIDs de Dash to Dock y Blur my Shell (`gnome-extensions list`) y nombres AUR (`yay -Si gnome-shell-extension-dash-to-dock gnome-shell-extension-blur-my-shell`). Registrar los hallazgos en el informe.

- [ ] **Step 1: Tests que fallan** (`tests/theme_test.sh`, mismo estilo que `dev_test.sh`: `DRY_RUN=1`, `sudo(){ "$@"; }`, `_has_yay(){ return 0; }`, `HOME=$(mktemp -d)`)

```bash
test_theme_commands() {
  _th_setup; ACCENT=slate; _th_run module_theme
  assert_contains "$out" "git clone --depth 1 --branch 2026-09-10"
  assert_contains "$out" "install.sh -c dark -o normal -b -l --shell -i arch -normal"
  assert_contains "$out" "install.sh -t grey"
  assert_contains "$out" "gsettings set org.gnome.desktop.interface icon-theme MacTahoe-grey-dark"
  assert_contains "$out" "gsettings set org.gnome.desktop.interface cursor-theme MacTahoe-dark"
  assert_contains "$out" "gnome-extensions enable user-theme@gnome-shell-extensions.gcampax.github.com"
  assert_contains "$out" "tweaks.sh -d"
  assert_not_contains "$out" "apple"; assert_not_contains "$out" "sudo ./install.sh"
}
test_theme_clone_reused_when_tag_matches() {
  _th_setup; _theme_clone_tag() { echo 2026-09-10; }; _th_run module_theme
  assert_not_contains "$out" "git clone"
}
test_theme_reclones_on_other_tag() {
  _th_setup; _theme_clone_tag() { echo 2025-01-01; }; _th_run module_theme
  assert_contains "$out" "git clone --depth 1 --branch 2026-09-10"
}
test_theme_extensions_skip_installed() {
  _th_setup; _extension_installed() { return 0; }; _th_run module_theme
  assert_not_contains "$out" "gnome-shell-extension-dash-to-dock"
  _extension_installed() { return 1; }; _th_run module_theme
  assert_contains "$out" "gnome-shell-extension-dash-to-dock"
}
test_theme_firefox_only_with_profile() {
  _th_setup; _firefox_profile_exists() { return 1; }; _th_run module_theme
  assert_not_contains "$out" "tweaks.sh -f"; assert_contains "${NOTES[*]}" "Firefox"
  _firefox_profile_exists() { return 0; }; _th_run module_theme
  assert_contains "$out" "tweaks.sh -f default"
}
test_theme_install_failure_stops() {
  _th_setup; DRY_RUN=0; _theme_clone_tag() { echo 2026-09-10; }
  run() { [[ "$*" != *"install.sh -c dark"* ]]; }; pkg_install() { :; }; aur_install() { :; }
  module_theme > /dev/null 2>&1 && fail "expected non-zero"
}
test_theme_notes_logout() { _th_setup; _th_run module_theme; assert_contains "${NOTES[*]}" "sesión"; }
```
Sustituir los nombres de tema/iconos/cursor/UUID por los hallados en Step 0 si difieren.

- [ ] **Step 2:** FAIL.
- [ ] **Step 3: Implementar `modules/theme.sh`**
  - Constantes: `_THEME_TAG=2026-09-10`, URLs de ambos repos, caché `$HOME/.cache/arch-postinstall`, nombres de Step 0.
  - Dependencias: `pkg_install git sassc glib2 libxml2 gnome-shell-extensions` (+ el paquete de Step 0 si `glib-compile-resources` no está en `glib2`).
  - `_theme_fetch <url> <dir>`: si `_theme_clone_tag <dir>` ≠ tag → `run rm -rf <dir>` y `run git clone --depth 1 --branch "$_THEME_TAG" <url> <dir>`; fallo → `return 1`.
  - Ejecución en el directorio del clon con `run env -C <dir> ./install.sh …` (nunca `$SUDO`).
  - `gsettings`: `gtk-theme`, `org.gnome.shell.extensions.user-theme name`, `icon-theme MacTahoe-$(accent_icon)-dark`, `cursor-theme`.
  - Extensiones: por UUID, si `! _extension_installed` → `aur_install <paquete>`; después `soft_run gnome-extensions enable <uuid>` para las tres.
  - `soft_run env -C <gtk dir> ./tweaks.sh -d`; con `_firefox_profile_exists` → `soft_run env -C <gtk dir> ./tweaks.sh -f default`, si no `note "Abre Firefox una vez y ejecuta ./install.sh --only theme para tematizarlo"`.
  - Notas fijas: cerrar sesión para cargar extensiones; Chrome → Ajustes → Aspecto → GTK + "Usar la barra de título y los bordes del sistema".
  - `_firefox_profile_exists`: existe algún `*.default*` en `~/.mozilla/firefox` o `~/.config/mozilla/firefox`.
- [ ] **Step 4:** PASS + `bash -n modules/theme.sh`; `shellcheck -x modules/theme.sh` sin errores nuevos (los avisos SC2148 de archivos sourced ya existen).
- [ ] **Step 5:** `./install.sh --dry-run --only theme` desde una terminal GNOME: solo líneas `DRY:`, sin clonar nada (`ls ~/.cache/arch-postinstall` no cambia).
- [ ] **Step 6: Commit** `feat(theme): MacTahoe theme, icons, cursor and GNOME extensions`
