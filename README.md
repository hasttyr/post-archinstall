# arch-postinstall

Script de post-instalación para Arch Linux, orientado a gaming y desarrollo. Está escrito en bash puro (sin dependencias extra; usa `whiptail` para el menú, que se instala si falta).

El script describe el estado objetivo de un Arch óptimo, no lo que hay instalado. En una máquina ya configurada solo aplica lo que falta: la re-ejecución es idempotente.

## Qué hace

- **base**: pacman (Color, ParallelDownloads, multilib), microcode, reflector, zram, ufw, sysctl (TCP BBR), timesyncd, `linux-lts` como kernel de respaldo, páginas de manual (`man`) y yay. Si `sbctl` ya tiene claves, firma systemd-boot y los kernels a partir de los paquetes de `/usr` (nunca lo que ya hay en la partición EFI). Con GRUB o limine, y el registro de claves en el firmware, sigue siendo manual. Si el firmware no tiene Setup Mode, usa `SECUREBOOT="shim"` (ver [Secure Boot sin Setup Mode](#secure-boot-sin-setup-mode-shim)).
- **snapshots**: snapper + snap-pac sobre btrfs (solo si `/` es btrfs).
- **gpu**: drivers según la GPU detectada (AMD, Intel, NVIDIA, híbridos). Con NVIDIA sola, también la aceleración de vídeo (`libva-nvidia-driver`).
- **laptop**: power-profiles-daemon y comprobaciones de suspensión y Wi-Fi (solo en portátiles).
- **desktop**: fuentes (Roboto en la interfaz), códecs, `.7z` y `.rar` (`7zip`, `unrar`), portales, ajustes de GNOME (tocar para hacer clic, luz nocturna, botones a la izquierda, modo oscuro y acento), Firefox en español (según tu `LANG`; variantes sin paquete propio usan `es-mx`), Google Chrome y, opcionalmente, Brave, Bluetooth e impresión. Quita las apps de GNOME que no se usan: control parental, Software, Web, Evince, escritorio remoto y compartir, Orca, tour y ayuda, y apps de nicho (Mapas, Tiempo, Contactos, Calendario, Relojes, Música, Decibels, Snapshot, Escáner, Caracteres, Registros, Visor de fuentes). `flatpak` solo si no tienes apps Flatpak.
- **theme**: tema MacTahoe (GTK, iconos y cursor) con efecto cristal y el logo de Arch, más las extensiones User Themes, Dash to Dock y Blur my Shell. El color de acento se elige en el menú (`ACCENT`). En pantallas de 1080p o más pone una fuente Terminus grande (`terminus-font`) en la consola y en la pantalla que pide la contraseña del disco, y `loglevel=3` al arranque para ocultar avisos del kernel.
- **shell**: zsh, starship, fastfetch, fzf, zoxide y plugins de repos oficiales, en un bloque gestionado de `~/.zshrc`. Pone `JetBrainsMono Nerd Font Mono 12` como fuente de la terminal y `nano` como editor (`EDITOR`).
- **gaming**: Steam, Mangohud, GameMode, ntsync, pipewire, scx_lavd y, opcionalmente, Lutris y Heroic.
- **git**: git y GitHub CLI: ajustes recomendados si no los tienes, y te pide nombre y email si faltan.
- **dev**: Docker (para Laravel Sail), Node vía fnm, Python vía uv, herramientas de CLI, VS Code (extensiones y `settings.json` de `claude-setup`, o de la copia en `files/vscode/`).
- **lamp** (opcional, no se marca por defecto): Apache con PHP (`mod_php`, `mod_rewrite` y `.htaccess` en `/srv/http`, que pasa a ser tuya), extensiones de MySQL y PostgreSQL, Composer, MariaDB, PostgreSQL y DBeaver. En btrfs crea los subvolúmenes `/var/lib/mysql` y `/var/lib/postgres` (sin copy-on-write), para que un rollback de snapper no revierta los datos. Inicializa las dos bases de datos, las deja arrancando con el sistema y te pide una contraseña para crear tu usuario en ambas. Se ejecuta con `./install.sh --only lamp` o marcándolo en el menú.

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

Módulos válidos para `--only`: `base snapshots gpu laptop desktop theme shell gaming git dev lamp`.

Si pides un módulo que necesita otro, el script añade ese otro y lo ejecuta antes, salvo que ya esté aplicado. Por ejemplo, `--only dev` añade `base` si aún no tienes yay y multilib.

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

- `SECUREBOOT`: vacío (por defecto) o `shim`. No sale en el menú: edítalo a mano. Ver [Secure Boot sin Setup Mode](#secure-boot-sin-setup-mode-shim).

## Secure Boot sin Setup Mode (shim)

Algunos portátiles (por ejemplo, Razer) no dejan borrar ni cambiar las claves de Secure Boot, así que `sbctl enroll-keys` no funciona. Con `SECUREBOOT="shim"` en `host.conf` (solo systemd-boot), el módulo base usa shim, firmado por Microsoft:

```text
firmware -> EFI/arch-shim/shimx64.efi (Microsoft) -> grubx64.efi (systemd-boot, tu clave) -> UKI/kernels (tu clave)
```

Qué hace:

1. Instala `sbctl`, `mokutil`, `efibootmgr` y `shim-signed-bin` (AUR), y crea las claves de sbctl si no existen. No las inscribe en el firmware.
2. Copia `shimx64.efi` y `mmx64.efi` a `EFI/arch-shim/` y firma systemd-boot como `grubx64.efi` (el nombre que shim carga). Un hook de pacman (`zz-arch-shim.hook`) vuelve a copiar shim cuando se actualiza, y el hook de sbctl vuelve a firmar systemd-boot y los kernels.
3. Comprueba que systemd-boot tiene sección SBAT (shim lo exige); si no la tiene, se detiene sin tocar el arranque.
4. Registra la clave de sbctl como MOK con `mokutil --import`, que pide una contraseña de un solo uso.
5. Crea la entrada de arranque `Arch Linux (shim)` y la pone la primera. La entrada `Linux Boot Manager` se conserva.

Después, con Secure Boot aún **desactivado**:

1. Reinicia. Sale la pantalla azul de MokManager: **Enroll MOK → Continue → Yes**, escribe la contraseña de `mokutil` y elige **Reboot**. Si no sale, el firmware no arrancó desde la entrada de shim: revisa el orden con `efibootmgr`.
2. Comprueba que el sistema arranca bien así y que `mokutil --test-key` ya no dice `is not enrolled` (vuelve a ejecutar el script: no repite la importación).
3. Activa Secure Boot en la BIOS. Comprueba con `mokutil --sb-state` (`SecureBoot enabled`).

Si algo falla al activarlo, desactiva Secure Boot en la BIOS y el sistema arranca como antes. `sbctl verify` marca `shimx64.efi` y `mmx64.efi` como no firmados: es normal, los firma Microsoft. No los firmes con sbctl. Con UKI (`/etc/kernel/cmdline`) también salen sin firmar `/boot/vmlinuz-*`: es normal, el arranque usa las UKI de `EFI/Linux/`, que sí se firman.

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

Además:

```sh
shellcheck -x install.sh lib/*.sh modules/*.sh tests/*.sh   # usa .shellcheckrc
bash tests/pkgs_check.sh   # todos los paquetes existen en los repos (con multilib) y en AUR
```

GitHub Actions (`.github/workflows/ci.yml`) ejecuta las tres cosas en un contenedor `archlinux` en cada push, en cada PR y una vez por semana, porque los paquetes de AUR cambian de nombre o desaparecen sin que haya commits aquí.

## Añadir un módulo

Crea `modules/<nombre>.sh` con una función `module_<nombre>` y esta cabecera:

```sh
# @order 75             # posición en la ejecución y en el menú
# @menu Texto del menú
# @deps base            # opcional: módulos que necesita (con @order menor)
# @optin                # opcional: no se marca por defecto
```

`install.sh` descubre el módulo solo: no hay que tocar la ayuda, el menú ni `--only`. Si otros módulos dependen del tuyo, define `module_<nombre>_done`, que devuelve 0 cuando lo que aporta ya está aplicado. Así no se vuelve a ejecutar sin necesidad. Sin esa función, el módulo se añade siempre que alguien lo necesite.
