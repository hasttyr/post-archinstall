# arch-postinstall

Script de post-instalación para Arch Linux, orientado a gaming y desarrollo. Está escrito en bash puro (sin dependencias extra; usa `whiptail` para el menú, que se instala si falta).

El script describe el estado objetivo de un Arch óptimo, no lo que hay instalado. En una máquina ya configurada solo aplica lo que falta: la re-ejecución es idempotente.

## Qué hace

- **base**: pacman (Color, ParallelDownloads, multilib), microcode, reflector, zram, ufw, sysctl (TCP BBR), timesyncd, `linux-lts` como kernel de respaldo, páginas de manual (`man`) y yay. Si `sbctl` ya tiene claves, firma systemd-boot y los kernels a partir de los paquetes de `/usr` (nunca lo que ya hay en la partición EFI). Con GRUB o limine, y el registro de claves en el firmware, sigue siendo manual.
- **snapshots**: snapper + snap-pac sobre btrfs (solo si `/` es btrfs).
- **gpu**: drivers según la GPU detectada (AMD, Intel, NVIDIA, híbridos). Con NVIDIA sola, también la aceleración de vídeo (`libva-nvidia-driver`).
- **laptop**: power-profiles-daemon y comprobaciones de suspensión y Wi-Fi (solo en portátiles).
- **desktop**: fuentes (Roboto en la interfaz), códecs, `.7z` y `.rar` (`7zip`, `unrar`), portales, ajustes de GNOME (tocar para hacer clic, luz nocturna, botones a la izquierda, modo oscuro y acento), Firefox en español (según tu `LANG`; variantes sin paquete propio usan `es-mx`), Google Chrome y, opcionalmente, Brave, Bluetooth e impresión. Quita las apps de GNOME que no se usan: control parental, Software, Web, Evince, escritorio remoto y compartir, Orca, tour y ayuda, y apps de nicho (Mapas, Tiempo, Contactos, Calendario, Relojes, Música, Decibels, Snapshot, Escáner, Caracteres, Registros, Visor de fuentes). `flatpak` solo si no tienes apps Flatpak.
- **theme**: tema MacTahoe (GTK, iconos y cursor) con efecto cristal y el logo de Arch, más las extensiones User Themes, Dash to Dock y Blur my Shell. El color de acento se elige en el menú (`ACCENT`).
- **shell**: zsh, starship, fastfetch, fzf, zoxide y plugins de repos oficiales, en un bloque gestionado de `~/.zshrc`. Pone `Agave Nerd Font Mono 12` como fuente de la terminal y `nano` como editor (`EDITOR`).
- **gaming**: Steam, Mangohud, GameMode, ntsync, pipewire, scx_lavd y, opcionalmente, Lutris y Heroic.
- **dev**: Docker (para Laravel Sail), Node vía fnm, Python vía uv, herramientas de CLI, VS Code (extensiones y `settings.json` de `claude-setup`, o de la copia en `files/vscode/`) y git: ajustes recomendados si no los tienes, y te pide nombre y email si faltan.

## Requisitos

- Arch Linux ya instalado.
- Un usuario normal con `sudo`. No ejecutes el script como root.
- Conexión a internet.
- Ejecútalo desde una terminal dentro de la sesión de GNOME (no desde una TTY): las fuentes y el VRR se aplican con `gsettings`.

## Uso

Haz un snapshot manual antes de la primera ejecución, por si hay que volver atrás:

```sh
sudo btrfs subvolume snapshot / /.snapshots-manual-antes
```

```sh
./install.sh              # menú si no hay host.conf; si existe, lo reutiliza
./install.sh --menu       # muestra siempre el menú
./install.sh --dry-run    # muestra lo que haría, sin cambiar nada
./install.sh --only a,b   # ejecuta solo esos módulos, sin menú
./install.sh -h           # ayuda
```

Módulos válidos para `--only`: `base snapshots gpu laptop desktop theme shell gaming dev`.

`--dry-run` también pide la contraseña de sudo, porque leer `/boot` y otros ficheros del sistema requiere root. No modifica nada, tampoco `host.conf`.

Si un paso falla, el script se detiene y muestra el módulo y el comando que falló (también queda en el log).

## Configuración por host

La primera ejecución detecta el hardware (CPU, GPU, portátil, sistema de archivos, bootloader, cifrado, kernels) y muestra el menú. Al confirmar, guarda las respuestas en `host.conf`.

- Ese fichero puede editarse a mano. No se sube a git (es de cada máquina); `host.conf.example` muestra el formato.
- Las ejecuciones siguientes lo reutilizan sin preguntar. Usa `--menu` para cambiarlo.
- `CLAUDE_SETUP_DIR`: ruta de tu repo `claude-setup` (por defecto `~/Proyectos/claude-setup`). Si no existe, VS Code se configura con la copia de `files/vscode/`. Para actualizar esa copia:

  ```bash
  cp ~/Proyectos/claude-setup/config/vscode/{extensions.txt,settings.json} files/vscode/
  ```

## Registro

Cada ejecución escribe un log en `~/.local/state/arch-postinstall/`, con el nombre `AAAA-MM-DD_HH-MM-SS.log`. Al final, el script imprime un resumen de notas y la ruta del log.

## Avisos importantes

- **Rollback con systemd-boot**: no hay arranque desde snapshots. El rollback es manual desde un live USB (ver [Rollback](#rollback)). Como red de seguridad se instala `linux-lts`; elígelo en el menú de systemd-boot si el kernel nuevo o el driver NVIDIA fallan. En sistemas con UKI (`/etc/kernel/cmdline`) se crea `linux-lts.preset` con `default_uki` para que aparezca en el menú.
- **Anticheat de kernel**: los juegos con anticheat de kernel (Valorant, etc.) no funcionan en Linux.
- **ufw**: bloquea Steam Remote Play y las transferencias LAN de Steam (puertos 27031-27036). Ábrelos con `ufw allow` si los usas.
- **Grupo `docker`**: pertenecer al grupo `docker` equivale a root. Además, Docker publica puertos saltándose ufw.
- **oh-my-zsh**: si `~/.zshrc` carga oh-my-zsh, sigue cargándose junto al bloque gestionado (compinit duplicado, arranque más lento). El script avisa y te sugiere quitar sus líneas. No lo toca: solo edita su propio bloque marcado (`# >>> arch-postinstall... >>>`).
- **Idempotencia**: volver a ejecutar el script no reinstala paquetes ni modifica ficheros ya correctos.

## Rollback

Con `rootflags=subvol=@` en la línea de arranque, `snapper rollback` no sirve: cambia el subvolumen por defecto y el arranque lo ignora. Restaura a mano desde un live USB:

```sh
cryptsetup open /dev/<particion-luks> root     # solo si el disco está cifrado
mount -o subvolid=5 /dev/mapper/root /mnt      # sin cifrado: el dispositivo btrfs directamente
mv /mnt/@ /mnt/@.broken
btrfs subvolume snapshot /mnt/@.broken/.snapshots/<N>/snapshot /mnt/@
# Nested subvolumes are not part of a snapshot: move them into the new @.
rmdir /mnt/@/.snapshots && mv /mnt/@.broken/.snapshots /mnt/@/
rmdir /mnt/@/var/lib/docker && mv /mnt/@.broken/var/lib/docker /mnt/@/var/lib/   # solo con el módulo dev
umount /mnt
reboot
```

`<N>` es el número del snapshot (`ls /mnt/@.broken/.snapshots`). Para el snapshot manual previo, usa `/mnt/@.broken/.snapshots-manual-antes`. Si `/.snapshots` se monta desde un subvolumen propio en `/etc/fstab` (p. ej. `@.snapshots`), el snapshot está en `/mnt/@.snapshots/<N>/snapshot` y la línea `.snapshots` del `mv` sobra. Cuando todo funcione, borra `@.broken` con `btrfs subvolume delete`.

## Tests

```sh
bash tests/run.sh
```

Imprime `PASS` o `FAIL` por cada test y sale con código distinto de cero si alguno falla. Para una comprobación de sintaxis rápida: `for f in install.sh lib/*.sh modules/*.sh; do bash -n "$f"; done`.
