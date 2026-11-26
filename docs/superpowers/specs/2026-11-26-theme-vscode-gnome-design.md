# Tema, ajustes de GNOME y VS Code — diseño

Fecha: 2026-11-26. Amplía `2026-11-26-arch-postinstall-design.md`.

## Intención

Tras reinstalar, lo que hoy se hace a mano es instalar las extensiones de VS Code y configurar GNOME. El objetivo es que el script lo deje listo:

- Un escritorio con estética pulida **inspirada** en macOS, sin su identidad de marca: nada de manzana, nada de wallpapers de macOS, sin parecer una imitación.
- Todas las ventanas lo más parecidas posible, con los botones cerrar/minimizar/maximizar a la izquierda.
- VS Code configurado del todo, con lo que ya define `claude-setup`.

El proyecto se mantiene mínimo: solo entra lo que se configura hoy a mano.

## Objetivos

1. **Módulo nuevo `theme`**:
   - Tema GTK MacTahoe, iconos MacTahoe y cursor MacTahoe.
   - Extensiones User Themes, Dash to Dock y Blur my Shell.
2. **Módulo `desktop`**: ajustes de GNOME por `gsettings`:
   - Tocar para hacer clic.
   - Luz nocturna.
   - Botones a la izquierda.
   - Fuente Roboto.
3. **Módulo `dev`**: extensiones y `settings.json` de VS Code, tomados de `claude-setup`.
4. **Menú**: elegir el color de acento, que se guarda por máquina.

## No objetivos

- La parte de Claude Code de `claude-setup` (plugins, MCP, índice de documentación). Su README la deja manual a propósito.
- El tema de GDM (pantalla de login): necesita root y suele romperse con cada actualización de GNOME.
- Wallpapers.
- Tema para Flatpak, que está desactivado por defecto.
- Desinstalar extensiones de VS Code que no estén en la lista.
- Arreglar el HDMI del portátil. Está aparcado y se trata aparte.

## Anti-objetivos

- La manzana en el panel o en el botón de aplicaciones, o cualquier logo de Apple.
- Sobrescribir un `settings.json` de VS Code que ya exista. Es JSONC y combinarlo no es fiable.
- Que un fallo del tema deje a medias otros módulos. Por eso `theme` es un módulo propio, que se puede desmarcar.

## Enfoques

- **A. Módulo `theme` aparte (elegido).**
  - Clona los repos de MacTahoe en un tag fijo y ejecuta su `install.sh` y `tweaks.sh` con las opciones elegidas.
  - Los ajustes de GNOME van en `desktop`.
  - Aísla el único paso que ejecuta scripts de terceros.
- **B. Todo en `desktop`.** Descartado: mezcla ajustes seguros con scripts de terceros, y un fallo del tema corta `desktop`.
- **C. Paquetes de AUR (`mactahoe-gtk-theme`, `mactahoe-icon-theme`).** Descartado: instalan sin opciones. Se pierden el logo de Arch, el tema para libadwaita (`-l`), el desenfoque y el arreglo de Dash to Dock.

## Decisiones del usuario

- **Tema GTK**: https://github.com/vinceliuice/MacTahoe-gtk-theme.
- **Iconos y cursor**: https://github.com/vinceliuice/MacTahoe-icon-theme (el cursor está en `cursors/`).
- **Logo del panel**: Arch (`--shell -i arch`).
- **Acento**:
  - Azul por defecto. Lo sigue el tema (acento adaptativo: sin `-f`).
  - Se pregunta en el menú y se guarda como `ACCENT` en `hosts/*.conf`.
- **Ajustes de GNOME**: tocar para hacer clic, luz nocturna, Dash to Dock y botones a la izquierda (`close,minimize,maximize:appmenu`).
- **VS Code**:
  - Fuente: `CLAUDE_SETUP_DIR` (por defecto `~/Proyectos/claude-setup`) cuando existe. Si no, una copia dentro de este repo, en `files/vscode/` (`extensions.txt` y `settings.json`).
  - No se clona nada. `claude-setup` es privado y clonarlo exigiría tener la sesión de `gh` iniciada.

## Diseño

### Menú y configuración

- **Clave `ACCENT`**:
  - Se añade a `CONF_KEYS`. Si falta, vale `blue`, igual que `BRAVE`.
  - Valores: los acentos de GNOME que tienen variante de icono. Son `blue purple pink red orange yellow green slate`, con `slate` que corresponde al icono `grey`.
  - `teal` queda fuera porque los iconos no tienen esa variante.
- **En el menú**: tras los extras, un `whiptail --radiolist` "Color de acento", con el valor actual marcado.
- **Clave `CLAUDE_SETUP_DIR`**: opcional en el `.conf`. Por defecto `$HOME/Proyectos/claude-setup`.
- **Módulos**: `theme` se añade a `ALL_MODULES` después de `desktop`, y aparece en el checklist como "Tema MacTahoe".

### `desktop`: ajustes de GNOME

Todo con `run gsettings set …`, idempotente:

- **Touchpad**: `org.gnome.desktop.peripherals.touchpad tap-to-click true`.
- **Luz nocturna**: `org.gnome.settings-daemon.plugins.color night-light-enabled true` y `night-light-schedule-automatic true`.
- **Botones**: `org.gnome.desktop.wm.preferences button-layout 'close,minimize,maximize:appmenu'`.
- **Modo oscuro**: `org.gnome.desktop.interface color-scheme 'prefer-dark'`.
- **Acento**: `org.gnome.desktop.interface accent-color "$ACCENT"`.
- **Fuentes**:
  - Paquete `ttf-roboto`.
  - `org.gnome.desktop.interface font-name 'Roboto 11'` y `document-font-name 'Roboto 12'`.
  - La fuente monoespaciada sigue en `shell`, con Agave.

### `theme`: MacTahoe y extensiones

1. **Dependencias**: `pkg_install git sassc glib2 libxml2 gnome-shell-extensions`. El builder confirma si `glib-compile-resources` está en `glib2` o en `glib2-devel`.
2. **Repos**:
   - Se clonan con `git clone --depth 1 --branch <TAG>` en `~/.cache/arch-postinstall/<repo>`.
   - Si el clon ya está en ese tag, se reutiliza.
   - Tags fijos en constantes del módulo: GTK `2026-09-10` e iconos `2026-09-10`, los últimos publicados hoy.
   - Subir de versión es cambiar la constante.
3. **Tema GTK**:
   ```
   ./install.sh -c dark -o normal -b -l --shell -i arch -normal
   ```
   - Sin `-f` (el acento sigue a GNOME) y sin `-HD`.
   - Nunca con sudo: el script del autor se niega.
   - El builder valida que el parser de `--shell` acepta `-i arch -normal` en una sola llamada (el informe del repo avisa de que ese parser es raro).
4. **Iconos y cursor**:
   ```
   ./install.sh -t <icono del acento>
   ```
   Instala también los cursores en `~/.local/share/icons/MacTahoe{,-light,-dark}/cursors`.
5. **Aplicar**:
   - `org.gnome.desktop.interface gtk-theme` y `org.gnome.shell.extensions.user-theme name`: el nombre de la variante instalada.
   - `icon-theme`: `MacTahoe-<icono>-dark`.
   - `cursor-theme`: `MacTahoe-dark`.
   - El builder confirma los nombres reales tras instalar y los fija en el código. No se adivinan.
6. **Extensiones**:
   - User Themes viene en `gnome-shell-extensions`.
   - Dash to Dock y Blur my Shell: si `gnome-extensions info <uuid>` ya las encuentra, no se instalan. Si no, se instalan desde AUR (`gnome-shell-extension-dash-to-dock` y `gnome-shell-extension-blur-my-shell`).
   - Las tres se activan con `gnome-extensions enable`.
   - En Wayland una extensión nueva no carga hasta cerrar sesión, así que queda una nota.
7. **Ajustes extra de MacTahoe**:
   - `./tweaks.sh -d` arregla Dash to Dock.
   - `./tweaks.sh -f default` aplica el tema a Firefox, solo si ya existe un perfil de Firefox. Si no, queda una nota: "abre Firefox una vez y ejecuta `--only theme`".
8. **Errores**:
   - Si falla un `install.sh` o el clon, el módulo devuelve 1 y el script se detiene, como cualquier otro módulo.
   - Los ajustes de `tweaks.sh` y la activación de extensiones solo avisan, no detienen nada.
9. **Ventanas que no siguen el tema** (solo notas, sin automatizar):
   - **Chrome**: en Ajustes → Aspecto, elige "GTK" y "Usar la barra de título y los bordes del sistema".
   - **VS Code**: dibuja su propia barra de título. Para que use los botones del tema, el usuario descartó `"window.titleBarStyle": "native"`. Este repo no toca el título de VS Code; las alternativas (`native` + `"window.menuBarVisibility": "toggle"`, o `"window.controlsStyle": "hidden"`) son decisión del usuario en `claude-setup`.

### `dev`: VS Code

- **Origen de los archivos**: `${CLAUDE_SETUP_DIR}/config/vscode` si existe. Si no, `files/vscode`.
- **Extensiones**:
  - Para cada línea de `extensions.txt`, `code --install-extension <id>`.
  - Un fallo solo avisa, sin detener el módulo ni marcar `FAILED_CMD`. Ejemplo: `remote-wsl` no existe en Open VSX.
  - Las extensiones ya instaladas no se reinstalan.
- **`settings.json`**: se copia a la ruta del build activo (`Code - OSS` o `Code`) solo si no existe. Si ya existe, queda una nota. Después se ejecuta `set_vscode_font` como hasta ahora.
- **Copia vendorizada**: el README documenta cómo actualizarla:
  ```
  cp ~/Proyectos/claude-setup/config/vscode/{extensions.txt,settings.json} files/vscode/
  ```

## Lo que se deja al builder

- Los nombres exactos de los temas, los iconos y el cursor tras instalar.
- El paquete que da `glib-compile-resources`.
- Que el parser de `--shell` acepte las opciones en una sola llamada.
- Los nombres de los paquetes AUR de las extensiones y si funcionan con GNOME 51.
- Tests:
  - Con DRY_RUN y funciones seam, como el resto del repo: `_theme_clone`, `_extension_installed` y `_firefox_profile_exists`.
  - Se comprueban las órdenes generadas, el acento elegido, que no se sobrescribe `settings.json` y el fallback a `files/vscode`.

## Riesgos

- MacTahoe y sus extensiones pueden romperse con versiones nuevas de GNOME. El tag fijo limita el daño, y `--only theme` permite reintentarlo.
- `-l` sobrescribe `~/.config/gtk-4.0`. Con eso, el cambio claro/oscuro de las apps libadwaita deja de funcionar. Se acepta porque se fija en oscuro.
