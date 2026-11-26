# arch-postinstall — diseño

Fecha: 2026-11-26

## Intención

El script describe el **estado objetivo** de un Arch óptimo para gaming + desarrollo, no lo que hay instalado ahora. Una máquina recién instalada recibe todo. En una ya configurada solo se salta lo que ya cumple (idempotencia).

Script de post-instalación para **mis dos máquinas Arch** (portátil y sobremesa, ambas GNOME).
Se ejecuta sobre un Arch ya instalado (p. ej. con archinstall) y lo deja:

1. **Para jugar como en SteamOS:** que todos los juegos posibles vayan bien y no se eche de menos Windows.
2. **Para desarrollar:** Laravel con Sail (Docker), Vue/TS y Python con uv.
3. **Afinado y mantenible:** snapshots, mantenimiento automático y hardware bien soportado.

Estilo archinstall: detecta el hardware, propone lo detectado en un menú, guarda las elecciones por máquina y se puede re-ejecutar.

## Objetivos

- Detectar CPU, GPU (AMD / Intel / NVIDIA / híbrida), portátil o sobremesa, filesystem, cifrado y gestor de arranque.
- Mostrar un menú `whiptail` con lo detectado ya marcado. Guardar las elecciones en `hosts/<hostname>.conf`.
- Re-ejecución idempotente: solo aplica lo que falta y nunca duplica configuración.
- Que el mismo repo sirva para las dos máquinas.

## No objetivos

- Instalador genérico para otras personas.
- Instalar Arch (particionar, bootstrap). Eso lo hace archinstall.
- Sesión tipo consola o arranque directo a Big Picture. "SteamOS" aquí significa compatibilidad y rendimiento dentro de GNOME.
- Gestión de dotfiles personales (tema de editor, alias, etc.) más allá de lo mínimo de shell.
- Soporte de otros escritorios aparte de GNOME.

## Anti-objetivos (fallaría aunque funcione)

- Instalar paquetes que no aportan: nada de "por si acaso". Una dependencia entra solo si potencia una app elegida o completa el sistema (códecs, fuentes, firmware).
- Romper el arranque o dejar el sistema sin vuelta atrás.
- Necesitar dependencias externas para que el script arranque.
- Re-ejecutar y duplicar líneas en archivos de config, o reinstalar todo cada vez.

## Restricciones

- Bash + `whiptail` (paquete `libnewt`) únicamente. Si falta `whiptail`, se instala lo primero.
- Se ejecuta como **usuario normal con sudo**, no como root, porque el AUR (`yay`) no admite root. `sudo` solo donde haga falta.
- Hardware conocido del portátil:
  - Ryzen AI 9 365 + Radeon 880M (iGPU) + RTX 5060 Mobile (híbrida).
  - Wifi MediaTek MT7925.
  - Chassis 10.
  - LUKS (`cryptdevice`, hook `encrypt`), btrfs con subvolumen `@`, `linux-zen`, `mkinitcpio`, probablemente systemd-boot.
  - Ya instalado: `nvidia-open-dkms`, `nvidia-prime`, `zram-generator`, `yay`.
- Hardware del sobremesa: desconocido. Lo resuelve la detección.

## Approaches

| | Enfoque | Trade-off |
|---|---|---|
| **A (elegido)** | Bash modular + `whiptail` + `hosts/*.conf` | Cero dependencias, legible, menú tipo archinstall. La idempotencia se escribe a mano. |
| B | Ansible | Idempotencia de serie, pero añade Python/Ansible, no tiene menú y es pesado para dos máquinas. |
| C | Python TUI (como archinstall) | Menús ricos, pero más código y librerías antes de arrancar. |

Elegido **A**: cumple "no instalar lo innecesario" y da el menú pedido.

## Estructura

```
arch-postinstall/
  install.sh          # entrada: args, detección, menú, ejecución de módulos
  lib/
    common.sh         # log, run (respeta --dry-run), pkg_install, aur_install, ensure_line, enable_service
    detect.sh         # funciones detect_* que imprimen valores
  modules/
    base.sh           # pacman.conf, multilib, mirrors, mantenimiento, zram, oomd, firmware
    snapshots.sh      # snapper + snap-pac (+ integración con el bootloader si procede)
    gpu.sh            # drivers según GPU, 32 bits, híbrida
    laptop.sh         # energía, brillo, suspensión
    desktop.sh        # GNOME: fuentes, códecs, bluetooth, impresión, flatpak opcional
    gaming.sh         # steam, proton, gamemode, gamescope, mangohud, mandos, sysctl
    shell.sh          # zsh afinado: plugins, historial, fzf, starship, fastfetch
    dev.sh            # docker, fnm, uv, cli tools, vscode
  hosts/
    <hostname>.conf   # elecciones guardadas (se generan; se pueden versionar)
```

## Flujo de `install.sh`

```
./install.sh            # si existe hosts/$(hostname).conf: lo aplica; si no: detecta + menú + guarda + aplica
./install.sh --menu     # fuerza el menú (precargado con el .conf existente)
./install.sh --dry-run  # imprime lo que haría, sin cambiar nada
./install.sh --only gaming,dev   # ejecuta solo esos módulos
```

1. Comprobaciones previas: Arch, no root, `sudo` válido, conexión a red. Instala `whiptail` si falta.
2. Detección: `detect.sh`.
3. Menú (checklist por módulo y sub-opciones) con valores por defecto = detección o `.conf`.
4. Guardar `hosts/<hostname>.conf`.
5. Ejecutar los módulos elegidos en orden fijo: base, snapshots, gpu, laptop, desktop, shell, gaming, dev.
6. Al final: resumen de lo aplicado, avisos (p. ej. "reinicia por el driver" o "cierra sesión por el grupo docker") y ruta del log.

Log en `~/.local/state/arch-postinstall/<fecha>.log`. Si un módulo falla, el script para, muestra el módulo y el comando y no sigue con los demás.

### Formato de `hosts/<hostname>.conf`

Variables bash simples, cargadas con `source`:

```bash
GPU="hybrid-amd-nvidia"   # amd | intel | nvidia | hybrid-amd-nvidia | hybrid-intel-nvidia
LAPTOP=1
MODULES="base snapshots gpu laptop desktop shell gaming dev"
FLATPAK=0
GAMING_LAUNCHERS="lutris heroic"   # subconjunto opcional
```

El menú ofrece las opciones concretas. El builder decide las claves exactas.

## Detección (`lib/detect.sh`)

- **CPU:** `vendor_id` de `/proc/cpuinfo`, con valores `amd` o `intel`. Se usa para el microcódigo `amd-ucode`/`intel-ucode`, si no está ya.
- **GPU:** `lspci -nn`, clases 0300/0302/0380, por vendor ID: `1002` AMD, `8086` Intel, `10de` NVIDIA. Dos vendors distintos = híbrida.
- **NVIDIA:** `nvidia-open` / `nvidia-open-dkms` para Turing o más nuevas, que cubre la RTX 5060. Se usa la variante `-dkms` si el kernel no es `linux`. GPUs anteriores a Turing: solo avisar, sin soporte específico.
- **Portátil:** `/sys/class/dmi/id/chassis_type` ∈ {8, 9, 10, 14, 31, 32} o existe `/sys/class/power_supply/BAT*`.
- **Filesystem raíz:** `findmnt -no FSTYPE /`. Snapshots solo si es `btrfs`.
- **Bootloader:**
  - systemd-boot: `bootctl is-installed`.
  - GRUB: paquete `grub` + `/boot/grub`.
  - Limine: paquete `limine`.
- **Cifrado:** `cryptdevice=` o `rd.luks` en `/proc/cmdline`.
- **Kernels instalados:** `pacman -Qq linux linux-zen linux-lts...`. Sirve para escoger los paquetes `-headers` y `-dkms`.
- **Bluetooth:** existe `/sys/class/bluetooth`.

## Módulos

### base
- `pacman.conf`: `Color`, `ParallelDownloads`, `ILoveCandy` opcional, `[multilib]` habilitado.
- Microcódigo de CPU.
- `reflector` con timer semanal, selección automática sin país fijo: `--protocol https --age 12 --latest 20 --sort rate`.
- `pacman-contrib`: `paccache.timer`.
- `fstrim.timer`.
- `zram-generator` con config (`zram-size = ram / 2`, `zstd`). Si ya existe config, respetarla.
- `systemd-oomd` habilitado.
- `systemd-timesyncd` habilitado (hora correcta para TLS, git y Steam).
- Kernel de respaldo `linux-lts` + `linux-lts-headers`. Si un kernel nuevo o el driver NVIDIA fallan, se elige LTS en el menú de systemd-boot. Se instala solo si `linux-lts` no es ya el único kernel.
- Firewall `ufw`: `default deny incoming`, `default allow outgoing`, `ufw enable`, `ufw.service` habilitado. Aviso en README: Docker publica puertos saltándose ufw.
- Red: `/etc/sysctl.d/80-network.conf` con `net.core.default_qdisc = fq` y `net.ipv4.tcp_congestion_control = bbr`.
- `fwupd`.
- AUR helper: `yay` si no existe (clonar y `makepkg -si` en un directorio temporal).

### snapshots (solo btrfs)
- `snapper` + `snap-pac`, con config `root` para `/`.
- Cuidado con el layout de archinstall: si existe el subvolumen `@.snapshots` montado en `/.snapshots`, `snapper create-config` falla. Aplicar el procedimiento estándar (desmontar, crear config, borrar el `.snapshots` que crea snapper y remontar el existente).
- Límites de retención razonables (p. ej. 5 hourly / 7 daily, sin timeline para `@home`).
- **Arranque desde snapshot** según el bootloader:
  - GRUB: `grub-btrfs` + `grub-btrfsd`.
  - Limine: `limine-snapper-sync` (AUR).
  - systemd-boot: sin integración automática. Avisar de que el rollback es manual (`snapper rollback` desde un live USB o desde el sistema si arranca). **No cambiar el bootloader** (decidido por el usuario).

### gpu
- **AMD:** `mesa`, `lib32-mesa`, `vulkan-radeon`, `lib32-vulkan-radeon`, `libva-mesa-driver` (si sigue existiendo en repos; si no, viene en mesa).
- **Intel:** `mesa`, `lib32-mesa`, `vulkan-intel`, `lib32-vulkan-intel`, `intel-media-driver`.
- **NVIDIA:**
  - Paquetes: `nvidia-open(-dkms)`, `nvidia-utils`, `lib32-nvidia-utils`, `nvidia-settings`, headers del kernel si es dkms.
  - Arranque: `nvidia_drm.modeset=1` (en drivers recientes ya viene por defecto; añadir solo si falta).
  - Suspensión: habilitar `nvidia-suspend`, `nvidia-hibernate` y `nvidia-resume`.
  - Módulos NVIDIA en `MODULES` de mkinitcpio solo si hace falta. Regenerar initramfs si se toca.
- **Híbrida:**
  - `nvidia-prime` (`prime-run`).
  - Escritorio en la iGPU y juegos en la dGPU. GNOME ofrece "Ejecutar con tarjeta gráfica dedicada" con `switcheroo-control`, que se instala y habilita.
  - Power management de la dGPU (RTD3) habilitado para que no gaste batería en reposo.
- Editar parámetros del kernel según el bootloader detectado:
  - systemd-boot: entradas en `/boot/loader/entries/*.conf`, o `/etc/kernel/cmdline` si usa UKI.
  - GRUB: `GRUB_CMDLINE_LINUX_DEFAULT` + `grub-mkconfig`.
  - Siempre con copia `.bak` antes de editar.

### laptop
- `power-profiles-daemon` (no TLP: choca con él y GNOME lo integra).
- `brightnessctl` solo si falla el brillo de GNOME. Por defecto no.
- Ajustes de suspensión: que funcione `s2idle` (Ryzen moderno) y aviso si no.
- Firmware MT7925: va en `linux-firmware`. Comprobar solo que la interfaz existe.

### desktop (GNOME)
- Fuentes: `noto-fonts`, `noto-fonts-cjk`, `noto-fonts-emoji`, `ttf-agave-nerd` (Agave Nerd Font, elegida por el usuario para terminal y VS Code).
- Códecs: `gst-plugins-good/bad/ugly`, `gst-libav`, `ffmpeg`.
- Bluetooth (si se detecta): `bluez`, `bluez-utils`, `bluetooth.service`.
- Impresión (opción en el menú, desactivada por defecto): `cups`, `system-config-printer`, `avahi` + `nss-mdns`.
- `xdg-desktop-portal-gnome`, `gnome-tweaks` (opcional).
- **Flatpak: opción desactivada por defecto.** Si se activa: `flatpak` + remoto Flathub.

### gaming
- `steam` (ya tiene sus deps de 32 bits vía multilib y gpu).
- `steam-devices` (si existe; en Arch las reglas pueden venir en `steam`, así que verificar).
- `protonup-qt` (AUR) para Proton-GE.
- `gamemode` + `lib32-gamemode`, usuario en el grupo `gamemode`.
- `gamescope`, `mangohud` + `lib32-mangohud`.
- Mandos: `xpadneo-dkms` (Xbox Bluetooth). El DualSense va con el kernel (`hid-playstation`), no instalar nada.
- Sysctl como SteamOS en `/etc/sysctl.d/80-gaming.conf`: `vm.max_map_count = 2147483642`. No meter más tuning sin motivo.
- `ntsync`: `/etc/modules-load.d/ntsync.conf` con `ntsync` (Proton 10+ lo usa). Solo si `modinfo ntsync` existe para el kernel.
- Planificador sched_ext: `scx-scheds` + `scx-tools`. `/etc/scx_loader.toml` con `default_sched = "scx_lavd"` y `default_mode = "Auto"`, y `scx_loader.service` habilitado. Opción del menú `SCX=1` por defecto.
- GNOME VRR y escalado fraccional: solo si existe la clave `org.gnome.mutter experimental-features`, añadir `variable-refresh-rate` y `scale-monitor-framebuffer` sin quitar los valores existentes. En GNOME 51 esa clave ya no existe y se configura desde Configuración → Pantallas. El script lo indica con un `note`.
- Opcionales del menú (desactivados por defecto): `lutris`, `heroic-games-launcher-bin`.
- `pipewire` baja latencia: ya viene bien. Solo comprobar que `pipewire-pulse` y `wireplumber` están activos.
- Aviso final: los juegos con anticheat de kernel no funcionan.

### shell (zsh afinado)
Objetivo: terminal cómoda y bonita, con todos los detalles afinados, sin frameworks pesados (sin oh-my-zsh). Solo paquetes de los repos oficiales, cargados directamente.

- `zsh` como shell del usuario (`chsh`) si no lo es.
- **Predicción:** `zsh-autosuggestions` sugiere en gris según el historial y se acepta con →.
- **Colores al escribir:** `zsh-syntax-highlighting` (comando válido en verde, inválido en rojo).
- **Historial en lista:** `fzf` con Ctrl+R abre el historial como lista filtrable con vista previa. Además, `zsh-history-substring-search`: ↑/↓ busca en el historial lo que ya has escrito.
- **Historial:**
  - 50 000 entradas, compartido entre terminales y guardado al momento.
  - Sin duplicados. Los comandos que empiezan con espacio no se guardan.
  - Opciones: `SHARE_HISTORY`, `HIST_IGNORE_ALL_DUPS`, `HIST_IGNORE_SPACE`, `HIST_REDUCE_BLANKS`.
- **Completado:**
  - `zsh-completions`.
  - Menú navegable con flechas (`zstyle ':completion:*' menu select`).
  - Sin distinguir mayúsculas y con colores de `LS_COLORS`.
  - Caché de completado.
  - Ctrl+T (archivos) y Alt+C (carpetas) con fzf.
- **Saltar entre carpetas:** `zoxide` (`z proyecto` salta a la carpeta más usada que coincida).
- **Prompt:** `starship` con un preset limpio (git, lenguaje del proyecto, duración del último comando, estado de error). Va en `~/.config/starship.toml`.
- **Alias útiles:** `ls`/`ll`/`la`/`tree` con `eza` (iconos), `cat` con `bat`, `grep` con color. Solo si la herramienta está instalada.
- **fastfetch:** instalado y mostrado al abrir una terminal interactiva (no en sesiones SSH ni dentro de VS Code). Config con logo pequeño y la info útil: SO, kernel, CPU, GPU, RAM, disco, uptime y paquetes.
- **Terminal:** `Agave Nerd Font` como fuente de la terminal de GNOME (vía `gsettings`/`dconf` del perfil por defecto de la terminal instalada: Ptyxis o GNOME Console/Terminal, según cuál esté), para que se vean los iconos.
- **Cómo se escribe la config:** todo va en `~/.zshrc`, dentro de un bloque marcado `# >>> arch-postinstall >>>` … `# <<< arch-postinstall <<<`. Al re-ejecutar solo se reescribe ese bloque. Lo que el usuario tenga fuera del bloque no se toca. `.zshrc` existente: `.bak` la primera vez.
- **Orden de carga:** completions, fzf, zoxide, starship y `zsh-autosuggestions` primero. Al final `zsh-syntax-highlighting` y justo después `zsh-history-substring-search` (orden que exigen sus docs).

### dev
- Antes de instalar Docker, si FS=btrfs y `/var/lib/docker` no existe: `btrfs subvolume create /var/lib/docker`. Un subvolumen anidado queda fuera de los snapshots de snapper.
- `/etc/docker/daemon.json` con `{"log-driver":"json-file","log-opts":{"max-size":"10m","max-file":"3"}}`, solo si no existe.
- `/etc/sysctl.d/80-dev.conf`: `fs.inotify.max_user_watches = 524288` y `fs.inotify.max_user_instances = 1024`.
- `docker`, `docker-compose`, `docker-buildx`. `docker.socket` habilitado y usuario en el grupo `docker` (aviso: equivale a root).
- `git`, `github-cli`, `ripgrep`, `jq`, `fd`, `fzf`, `bat`, `eza`.
- `fnm` (Node por proyecto) e instalación del LTS actual.
- `uv` (Python).
- `visual-studio-code-bin` (AUR) o `code` (OSS). Por defecto `-bin`, porque el OSS no trae el marketplace oficial.
- VS Code: `editor.fontFamily` y `terminal.integrated.fontFamily` = `'Agave Nerd Font'` en `~/.config/Code/User/settings.json`. Solo se fijan si no existen ya. Si el archivo tiene comentarios (JSONC) y `jq` no lo puede leer, no se toca y se muestra un aviso con las dos líneas para pegarlas a mano.
- Excluido: PHP, Composer y bases de datos en el sistema (todo va en Sail), pyenv/conda, nvm.

## Helpers comunes (`lib/common.sh`)

- `run <cmd…>`: lo loguea y lo ejecuta. Con `--dry-run` solo lo imprime.
- `pkg_install <pkgs…>`: filtra los ya instalados (`pacman -Qq`) e instala el resto con `pacman -S --needed --noconfirm`.
- `aur_install <pkgs…>`: igual, con `yay`.
- `ensure_line <file> <line>`: añade la línea solo si no existe (con sudo si el archivo es del sistema).
- `write_file <path> <content>`: escribe solo si el contenido cambia y hace `.bak` la primera vez.
- `enable_service <unit>`: `systemctl enable --now` si no está habilitado.
- `add_group <group>`: añade el usuario al grupo si no pertenece.

## Verificación

- `shellcheck` sobre todos los `.sh` (herramienta de desarrollo, no dependencia del script).
- `--dry-run` en este portátil: debe detectar `hybrid-amd-nvidia`, `LAPTOP=1`, `btrfs` y LUKS, y no proponer reinstalar lo ya instalado.
- Self-check de detección: `tests/detect_test.sh` llama a las funciones `detect_*` con un sysfs, un `lspci` y un `/proc` simulados. Como mínimo cubre GPU híbrida, sobremesa solo AMD y chassis de portátil. Cada función acepta una ruta raíz o comandos sustituibles para poder probarla.
- Ejecución real primero en el portátil, con snapshot manual previo.

## Decidido por el usuario

- Solo para sus dos máquinas, configurable por máquina.
- "SteamOS" = juegos funcionando y con buen rendimiento dentro de GNOME, no una sesión de consola.
- Dev con Docker/Sail; nada de PHP/DB en el sistema.
- Criterio de paquetes: solo lo que aporta a una app elegida o completa el sistema.
- Flatpak opcional, desactivado por defecto.
- GNOME en ambas máquinas.
- Enfoque A (bash + whiptail + hosts/*.conf).

## Decisiones mías (revisables)

- `power-profiles-daemon` en vez de TLP.
- `fnm` para Node, `visual-studio-code-bin`.
- Fuente Agave Nerd Font en terminal y VS Code (pedido por el usuario).
- Extras "óptimo" aprobados: linux-lts de respaldo, ufw, timesyncd, ntsync, scx_lavd, VRR/escalado de GNOME si aplica, subvolumen para Docker, rotación de logs de Docker, inotify alto, TCP BBR.
- Shell: plugins de repos sin oh-my-zsh, `fzf` para el historial en lista, `zoxide`, `starship`, fastfetch al abrir terminal (no en SSH ni VS Code).
- `xpadneo` para mandos Xbox. Sin extras para DualSense.
- Solo un sysctl de gaming (`vm.max_map_count`).
- No cambiar el bootloader. Con systemd-boot no hay arranque desde snapshot, solo aviso.
- Lutris/Heroic e impresión opcionales y desactivados.
- Mirrors automáticos con reflector (sin país fijo, ordenados por velocidad).

## Para el builder

- Nombres exactos de paquetes: verificar contra los repos actuales (algunos se renombran o fusionan, p. ej. `libva-mesa-driver`, `steam-devices`).
- Claves exactas del `.conf` y la disposición del menú `whiptail`.
- Retención concreta de snapper.
