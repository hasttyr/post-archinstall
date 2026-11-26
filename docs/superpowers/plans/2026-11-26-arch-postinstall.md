# arch-postinstall Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Bash post-install script that detects hardware, offers a whiptail menu, saves per-host choices and idempotently configures Arch for gaming, development and a polished zsh.

**Architecture:** `install.sh` sources `lib/common.sh` (side-effect helpers, all routed through `run`, so `DRY_RUN=1` prints instead of executing) and `lib/detect.sh` (pure functions reading from `$ROOT`-prefixed paths and overridable commands). Each `modules/<name>.sh` defines one function `module_<name>` that only calls helpers. Tests source the libs with `DRY_RUN=1` and fake roots/commands, then assert on printed output and on temp files.

**Tech Stack:** bash 5, whiptail (libnewt), pacman, yay. No other runtime deps. Tests: plain bash (`tests/run.sh`), `bash -n`, and `shellcheck` if installed.

**Spec:** `docs/superpowers/specs/2026-11-26-arch-postinstall-design.md`

## Global Constraints

- Runtime deps: bash + whiptail only. Install `libnewt` first if `whiptail` is missing.
- Run as a normal user with sudo. Refuse to run as root (`EUID == 0`), because yay rejects root.
- Every system change goes through `run`/helpers. `--dry-run` must change nothing.
- Idempotent: a re-run installs nothing already installed and duplicates no config line.
- Never change the bootloader. On systemd-boot, warn that snapshot rollback is manual.
- No PHP, Composer or DB on the host. No oh-my-zsh, pyenv, conda or nvm. Flatpak, printing, Lutris and Heroic default to off.
- Font: `ttf-agave-nerd`, family name `Agave Nerd Font`, in the GNOME terminal and VS Code.
- Reflector flags: `--protocol https --age 12 --latest 20 --sort rate --save /etc/pacman.d/mirrorlist`.
- Gaming sysctl file `/etc/sysctl.d/80-gaming.conf` contains exactly `vm.max_map_count = 2147483642`.
- Network sysctl `/etc/sysctl.d/80-network.conf`: `net.core.default_qdisc = fq`, `net.ipv4.tcp_congestion_control = bbr`. Dev sysctl `/etc/sysctl.d/80-dev.conf`: `fs.inotify.max_user_watches = 524288`, `fs.inotify.max_user_instances = 1024`.
- Target state, not current state: the script installs the full optimal set. Already-installed state only means a step is skipped.
- zshrc managed block markers: `# >>> arch-postinstall >>>` and `# <<< arch-postinstall <<<`.
- Log: `~/.local/state/arch-postinstall/<YYYY-mm-dd_HH-MM-SS>.log`.
- Code and comments in English. User-facing messages in Spanish.
- Version control: the project is not a git repo, and the user commits only on request. Each "Checkpoint" step = run tests, no commit unless the user asks.

## Review Focus

1. **Re-run after a partial failure:** a second run must skip finished steps and must not append duplicate lines. Covered by the idempotency tests in Task 1 and Task 7.
2. **Existing `~/.zshrc` with user content:** content outside the managed block survives byte for byte, and a second run leaves exactly one block. Covered in Task 1 (`test_write_block_preserves_outside`).
3. **VS Code `settings.json` with comments or already set:** if jq cannot parse it, leave it untouched and warn. Keys the user already set are never overwritten. Covered in Task 8.
4. **Kernel parameter already present** (`nvidia_drm.modeset=1` in a loader entry): the entry is not edited again. Covered in Task 5 (`test_kernel_param_no_dup`).
5. **archinstall layout with `/.snapshots` already mounted:** snapper must not run a plain `create-config` that fails. The documented unmount/remount sequence is used instead. Covered in Task 4.

---

### Task 1: Test harness and `lib/common.sh`

**Files:**
- Create: `lib/common.sh`, `tests/run.sh`, `tests/common_test.sh`

**Interfaces:**
- Produces (all in `lib/common.sh`):
  - Globals: `DRY_RUN` (0/1, default 0), `LOG_FILE`, `PACMAN_INSTALLED_CMD` (default `pacman -Qq`, override in tests), `SUDO` (default `sudo`).
  - `log <msg>` / `warn <msg>` / `die <msg>`: print to stderr and append to `$LOG_FILE` if set. `die` exits 1.
  - `run <cmd...>`: log `+ cmd`. With `DRY_RUN=1`, print `DRY: <cmd>` to stdout and return 0. Otherwise execute it.
  - `is_installed <pkg>`: return 0 if pkg is in `$PACMAN_INSTALLED_CMD` output.
  - `pkg_install <pkgs...>`: filter installed ones, then `run $SUDO pacman -S --needed --noconfirm <rest>`. No-op if nothing is left.
  - `aur_install <pkgs...>`: same filtering, then `run yay -S --needed --noconfirm <rest>`.
  - `ensure_line <file> <line> [sudo]`: append only if `grep -qxF` fails.
  - `write_file <path> <content> [sudo]`: write only if it differs. Make `<path>.bak` once if the file existed.
  - `write_block <file> <content>`: replace the text between the zshrc markers, or append a new block. Make `<file>.bak` once.
  - `enable_service <unit> [--user]`: `run [$SUDO] systemctl [--user] enable --now <unit>` unless `systemctl is-enabled` says enabled.
  - `add_group <group>`: `run $SUDO usermod -aG <group> $USER` unless `id -nG` already contains it.
- `tests/run.sh`: sources every `tests/*_test.sh`, runs every function named `test_*` in a subshell, and prints `PASS name` / `FAIL name`. Exit code = number of failures. Provides `assert_eq <exp> <got>`, `assert_contains <haystack> <needle>`, `assert_not_contains`. Tests use `mktemp -d` for files.

- [ ] **Step 1: Write the failing tests in `tests/common_test.sh`**

```bash
test_pkg_install_skips_installed() {
  DRY_RUN=1; PACMAN_INSTALLED_CMD="printf git\n"
  out=$(pkg_install git jq)
  assert_contains "$out" "DRY: sudo pacman -S --needed --noconfirm jq"
  assert_not_contains "$out" " git"
}
test_pkg_install_all_installed_noop() {
  DRY_RUN=1; PACMAN_INSTALLED_CMD="printf 'git\njq\n'"
  assert_eq "" "$(pkg_install git jq)"
}
test_ensure_line_idempotent() {
  f=$(mktemp); ensure_line "$f" "a=1"; ensure_line "$f" "a=1"
  assert_eq "1" "$(grep -c '^a=1$' "$f")"
}
test_write_block_preserves_outside() {
  f=$(mktemp); printf 'alias x=y\n' > "$f"
  write_block "$f" "one"; write_block "$f" "two"
  assert_eq "1" "$(grep -c '>>> arch-postinstall >>>' "$f")"
  assert_contains "$(cat "$f")" "alias x=y"
  assert_contains "$(cat "$f")" "two"; assert_not_contains "$(cat "$f")" "one"
  assert_eq "alias x=y" "$(cat "$f.bak")"
}
test_write_file_unchanged_no_bak_churn() {
  d=$(mktemp -d); write_file "$d/c" "x"; write_file "$d/c" "x"
  assert_eq "x" "$(cat "$d/c")"; [[ ! -e "$d/c.bak" ]] || fail "bak on new file"
}
```
`write_file`/`ensure_line` without the `sudo` argument write directly, so tests run unprivileged.

- [ ] **Step 2: Run and verify it fails**

Run: `bash tests/run.sh`. Expected: FAIL for each test (`lib/common.sh` is missing).

- [ ] **Step 3: Implement `tests/run.sh` and `lib/common.sh` with the interfaces above**

`write_block`: use awk to drop the old block, then append the markers + content. Use no sed on user content (it may contain `/` or `&`).

- [ ] **Step 4: Run and verify it passes**

Run: `bash tests/run.sh && bash -n lib/common.sh`. Expected: all PASS, exit 0.

- [ ] **Step 5: Checkpoint**

---

### Task 2: `lib/detect.sh`

**Files:**
- Create: `lib/detect.sh`, `tests/detect_test.sh`, `tests/fixtures/` (fake trees)

**Interfaces:**
- Globals: `ROOT` (default empty, prefixed to `/proc`, `/sys`, `/etc` reads), `LSPCI_CMD` (default `lspci -nn`), `FINDMNT_CMD` (default `findmnt -no FSTYPE /`), `BOOTCTL_CMD` (default `bootctl is-installed`).
- Produces (each prints one value to stdout):
  - `detect_cpu` → `amd` | `intel` | `unknown`
  - `detect_gpu` → `amd` | `intel` | `nvidia` | `hybrid-amd-nvidia` | `hybrid-intel-nvidia`. Takes only display classes `[0300]`, `[0302]` and `[0380]`. Vendor IDs: `1002` = AMD, `8086` = Intel, `10de` = NVIDIA.
  - `detect_laptop` → `1` | `0`. Prints `1` if `chassis_type` ∈ {8,9,10,14,31,32} or `$ROOT/sys/class/power_supply/BAT*` exists.
  - `detect_fs` → output of `$FINDMNT_CMD`.
  - `detect_bootloader` → `systemd-boot` | `grub` | `limine` | `unknown`
  - `detect_encrypted` → `1` if `$ROOT/proc/cmdline` has `cryptdevice=` or `rd.luks`
  - `detect_kernels` → space-separated installed packages from `linux linux-zen linux-lts linux-hardened`
  - `detect_bluetooth` → `1` if `$ROOT/sys/class/bluetooth` exists

- [ ] **Step 1: Write the failing tests**

```bash
test_gpu_hybrid_amd_nvidia() {
  LSPCI_CMD="cat tests/fixtures/lspci_laptop.txt"   # paste of this laptop's lspci lines (c4:00.0 10de:2d59 [0300], c5:00.0 1002:150e [0380], plus audio/network lines)
  assert_eq "hybrid-amd-nvidia" "$(detect_gpu)"
}
test_gpu_ignores_nvidia_audio() {
  LSPCI_CMD="printf '01:00.0 VGA compatible controller [0300]: AMD [1002:73bf]\n01:00.1 Audio device [0403]: NVIDIA [10de:22eb]\n'"
  assert_eq "amd" "$(detect_gpu)"
}
test_laptop_chassis() { ROOT=tests/fixtures/laptop; assert_eq "1" "$(detect_laptop)"; }   # chassis_type = 10
test_desktop_chassis() { ROOT=tests/fixtures/desktop; assert_eq "0" "$(detect_laptop)"; } # chassis_type = 3, no BAT
test_cpu_amd() { ROOT=tests/fixtures/laptop; assert_eq "amd" "$(detect_cpu)"; }          # vendor_id : AuthenticAMD
test_encrypted() { ROOT=tests/fixtures/laptop; assert_eq "1" "$(detect_encrypted)"; }    # cmdline with cryptdevice=
```

- [ ] **Step 2: Run, verify FAIL** (`bash tests/run.sh`)
- [ ] **Step 3: Implement the fixtures and `lib/detect.sh`**
- [ ] **Step 4: Run, verify PASS.** Also run `bash -c 'source lib/detect.sh; detect_gpu; detect_laptop; detect_fs; detect_encrypted'` on this laptop. Expected: `hybrid-amd-nvidia`, `1`, `btrfs`, `1`.
- [ ] **Step 5: Checkpoint**

---

### Task 3: `install.sh` (args, preflight, menu, host conf, module runner)

**Files:**
- Create: `install.sh`, `tests/install_test.sh`, `hosts/.gitkeep`

**Interfaces:**
- Consumes: Task 1 helpers, Task 2 `detect_*`.
- Produces:
  - CLI: `--menu`, `--dry-run`, `--only a,b`, `-h|--help`.
  - Host conf `hosts/$(hostname).conf` with keys `CPU GPU LAPTOP FS BOOTLOADER ENCRYPTED KERNELS BLUETOOTH MODULES FLATPAK PRINTING GAMING_LAUNCHERS SCX`. `GAMING_LAUNCHERS` is a subset of `lutris heroic`.
  - Module order constant: `ALL_MODULES=(base snapshots gpu laptop desktop shell gaming dev)`.
  - `defaults_from_detection` sets the globals above. `MODULES` = all, minus `snapshots` if FS≠btrfs, minus `laptop` if LAPTOP=0. FLATPAK=0, PRINTING=0, GAMING_LAUNCHERS="", SCX=1.
  - `save_conf <path>`: writes `KEY="value"` lines.
  - `run_modules <list>`: sources `modules/<m>.sh` and calls `module_<m>` in `ALL_MODULES` order. On failure it calls `die "Falló el módulo <m>"`.
  - `main "$@"` runs only when the file is executed, not sourced (`[[ ${BASH_SOURCE[0]} == "$0" ]]`), so tests can source it.
- Preflight: refuse root, check `/etc/arch-release`, check `sudo -v`, then `pkg_install libnewt` if `whiptail` is missing. Under `--dry-run`, skip `sudo -v`.
- Menu (whiptail, prefilled from the conf/detection):
  1. Checklist of modules.
  2. Checklist of optionals: Flatpak, Impresión, Lutris, Heroic, Planificador scx_lavd (on by default).
  3. Yes/no confirmation showing the detected hardware.
- End summary: prints the reboot/logout warnings collected by modules through `note <msg>` (add `note` to common.sh: appends to the `NOTES` array, printed at the end).

- [ ] **Step 1: Write the failing tests**

```bash
test_defaults_desktop_no_laptop_module() {
  source install.sh; detect_laptop(){ echo 0; }; detect_fs(){ echo ext4; }
  defaults_from_detection
  assert_not_contains " $MODULES " " laptop "; assert_not_contains " $MODULES " " snapshots "
  assert_eq "0" "$FLATPAK"
}
test_save_conf_roundtrip() {
  source install.sh; GPU=amd MODULES="base dev" FLATPAK=0; f=$(mktemp); save_conf "$f"
  unset GPU MODULES; source "$f"; assert_eq "amd" "$GPU"; assert_eq "base dev" "$MODULES"
}
test_refuses_root() { out=$(EUID=0 bash install.sh --dry-run 2>&1); assert_contains "$out" "root"; }
```
(If `EUID` is readonly, the test overrides it with `ALLOW_ROOT_CHECK_UID=0`. Read the uid from `${ALLOW_ROOT_CHECK_UID:-$EUID}`.)

- [ ] **Step 2: Run, verify FAIL**
- [ ] **Step 3: Implement `install.sh`**
- [ ] **Step 4: Run, verify PASS.** Also run `./install.sh --dry-run --menu` manually on the laptop. Expected: the menu opens with laptop, snapshots and GPU hybrid preselected. After confirming, `hosts/<hostname>.conf` exists. With no modules written yet, it dies cleanly on the missing `modules/base.sh`.
- [ ] **Step 5: Checkpoint**

---

### Module test pattern (Tasks 4–8)

Every module test sources `lib/common.sh`, `lib/detect.sh` and the module, sets `DRY_RUN=1`, `PACMAN_INSTALLED_CMD="printf ''"` (nothing installed) and the conf globals, calls `module_<name>`, and asserts on the `DRY:` lines. Helpers that read system files (`write_file`, `ensure_line` with sudo) print `DRY: write <path>` in dry-run mode. Add this to Task 1 if a module needs it; it must not touch the file.

### Task 4: `modules/base.sh` and `modules/snapshots.sh`

**Files:** Create `modules/base.sh`, `modules/snapshots.sh`, `tests/base_test.sh`

**Interfaces:**
- `module_base`:
  - pacman.conf: `Color` and `ParallelDownloads = 10` uncommented (sed on `#Color`, `#ParallelDownloads`). `[multilib]` + `Include = /etc/pacman.d/mirrorlist` enabled, then `pacman -Sy`.
  - Microcode `${CPU}-ucode`. Packages: `reflector pacman-contrib zram-generator fwupd`.
  - `/etc/xdg/reflector/reflector.conf` with the Global Constraints flags. Enable `reflector.timer`, `paccache.timer` and `fstrim.timer`.
  - `/etc/systemd/zram-generator.conf` (`[zram0]`, `zram-size = ram / 2`, `compression-algorithm = zstd`) only if the file does not exist.
  - Enable `systemd-oomd.service` and `systemd-timesyncd.service`.
  - Fallback kernel: `pkg_install linux-lts linux-lts-headers`, then `note "Kernel de respaldo: elige linux-lts en el menú de arranque si algo falla"`.
  - Firewall: `pkg_install ufw`. If `ufw status` is not active: `run $SUDO ufw default deny incoming`, `run $SUDO ufw default allow outgoing`, `run $SUDO ufw --force enable`. Then `enable_service ufw.service`.
  - `write_file /etc/sysctl.d/80-network.conf` per the Global Constraints.
  - If `yay` is missing: install `base-devel git`, then clone `https://aur.archlinux.org/yay-bin.git` into `mktemp -d` and run `makepkg -si --noconfirm`.
- `module_snapshots`:
  - Packages: `snapper snap-pac`.
  - If `snapper -c root list` fails: when `/.snapshots` is a mountpoint (`findmnt /.snapshots`), run umount → `snapper -c root create-config /` → `btrfs subvolume delete /.snapshots` → `mkdir /.snapshots` → `mount -a` → `chmod 750 /.snapshots`. Otherwise just `create-config`.
  - Set `TIMELINE_LIMIT_HOURLY=5 TIMELINE_LIMIT_DAILY=7 TIMELINE_LIMIT_WEEKLY=0 TIMELINE_LIMIT_MONTHLY=0 TIMELINE_LIMIT_YEARLY=0` via `snapper -c root set-config`. Enable `snapper-timeline.timer` and `snapper-cleanup.timer`.
  - Bootloader: grub → `grub-btrfs` + enable `grub-btrfsd`. limine → `aur_install limine-snapper-sync`. systemd-boot/unknown → `note "Rollback manual: ..."`.

- [ ] **Step 1: Failing tests**

```bash
test_base_reflector_flags()  { ...; out=$(module_base); assert_contains "$out" "reflector.conf"; }
test_base_lts_and_ufw() { out=$(module_base); assert_contains "$out" "linux-lts"; assert_contains "$out" "ufw --force enable"; assert_contains "$out" "80-network.conf"; }
test_snapshots_existing_mount() {
  findmnt(){ return 0; }; snapper(){ return 1; }; BOOTLOADER=systemd-boot
  out=$(module_snapshots); assert_contains "$out" "DRY: sudo umount /.snapshots"
  assert_contains "$out" "DRY: sudo btrfs subvolume delete /.snapshots"
}
test_snapshots_sdboot_no_grub_btrfs() {
  BOOTLOADER=systemd-boot; out=$(module_snapshots); assert_not_contains "$out" "grub-btrfs"
}
```
- [ ] **Step 2: Run, verify FAIL**
- [ ] **Step 3: Implement both modules**
- [ ] **Step 4: Run, verify PASS**
- [ ] **Step 5: Checkpoint**

---

### Task 5: `modules/gpu.sh` and `modules/laptop.sh`

**Files:** Create `modules/gpu.sh`, `modules/laptop.sh`, `tests/gpu_test.sh`

**Interfaces:**
- Produces `add_kernel_param <param>` in `modules/gpu.sh`:
  - systemd-boot: if `/etc/kernel/cmdline` exists, `ensure_line`-style token append there, then `mkinitcpio -P`. Otherwise edit each `$ROOT/boot/loader/entries/*.conf` `options` line, appending the token only if absent. Back up each file as `.bak`.
  - grub: `GRUB_CMDLINE_LINUX_DEFAULT` in `/etc/default/grub`, then `grub-mkconfig -o /boot/grub/grub.cfg`.
  - unknown: `note` with the param to add by hand.
- `module_gpu`:
  - AMD: `mesa lib32-mesa vulkan-radeon lib32-vulkan-radeon`.
  - Intel: `mesa lib32-mesa vulkan-intel lib32-vulkan-intel intel-media-driver`.
  - NVIDIA: `nvidia-open-dkms` + `<kernel>-headers` for every entry in KERNELS, or `nvidia-open` if KERNELS is exactly `linux`. Plus `nvidia-utils lib32-nvidia-utils nvidia-settings`.
  - NVIDIA boot param: `add_kernel_param nvidia_drm.modeset=1` only if `/sys/module/nvidia_drm/parameters/modeset` ≠ `Y`.
  - NVIDIA suspend: enable `nvidia-suspend.service`, `nvidia-hibernate.service` and `nvidia-resume.service`.
  - NVIDIA modprobe: `/etc/modprobe.d/nvidia.conf` = `options nvidia NVreg_PreserveVideoMemoryAllocations=1 NVreg_DynamicPowerManagement=0x02`.
  - Hybrid: both vendor sets + `nvidia-prime switcheroo-control`, enable `switcheroo-control.service`.
  - Any NVIDIA: `note "Reinicia para cargar el driver NVIDIA"`.
  - Before writing packages, verify names with `pacman -Si` (dry-run included). Skip and `warn` any that do not exist (spec: names may change).
- `module_laptop`: `power-profiles-daemon`, enabled. Warn if `tlp` is installed (conflict). Warn if `/sys/power/mem_sleep` lacks `s2idle`. Warn if no wireless interface exists in `/sys/class/net/*/wireless`.

- [ ] **Step 1: Failing tests**

```bash
test_gpu_hybrid_packages() { GPU=hybrid-amd-nvidia KERNELS=linux-zen; out=$(module_gpu)
  assert_contains "$out" "nvidia-open-dkms"; assert_contains "$out" "linux-zen-headers"
  assert_contains "$out" "vulkan-radeon"; assert_contains "$out" "switcheroo-control"; }
test_kernel_param_no_dup() { ROOT=$(mktemp -d); mkdir -p $ROOT/boot/loader/entries
  echo "options root=x nvidia_drm.modeset=1" > $ROOT/boot/loader/entries/a.conf; BOOTLOADER=systemd-boot; DRY_RUN=0; SUDO=""
  add_kernel_param nvidia_drm.modeset=1; assert_eq "1" "$(grep -o 'nvidia_drm.modeset=1' $ROOT/boot/loader/entries/a.conf | wc -l)"; }
test_kernel_param_appends() { ...same with "options root=x"...; assert_contains "$(cat …/a.conf)" "options root=x nvidia_drm.modeset=1"; }
```
- [ ] **Step 2–4: FAIL → implement → PASS**
- [ ] **Step 5: Checkpoint**

---

### Task 6: `modules/desktop.sh` and `modules/gaming.sh`

**Files:** Create `modules/desktop.sh`, `modules/gaming.sh`, `tests/desktop_gaming_test.sh`

**Interfaces:**
- `module_desktop`:
  - Packages: `noto-fonts noto-fonts-cjk noto-fonts-emoji ttf-agave-nerd gst-plugins-good gst-plugins-bad gst-plugins-ugly gst-libav ffmpeg xdg-desktop-portal-gnome`.
  - BLUETOOTH=1: `bluez bluez-utils` + `bluetooth.service`.
  - PRINTING=1: `cups system-config-printer avahi nss-mdns` + `cups.socket` + `avahi-daemon.service`.
  - FLATPAK=1: `flatpak` + `flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo`.
- `module_gaming`:
  - Packages: `steam gamemode lib32-gamemode gamescope mangohud lib32-mangohud` + `add_group gamemode`. AUR: `protonup-qt xpadneo-dkms`.
  - `steam-devices`: install only if `pacman -Si steam-devices` succeeds.
  - sysctl file per the Global Constraints, then `run $SUDO sysctl --system`.
  - ntsync: if `modinfo ntsync` succeeds, `write_file /etc/modules-load.d/ntsync.conf "ntsync"` + `run $SUDO modprobe ntsync`.
  - SCX=1: `pkg_install scx-scheds scx-tools`, `write_file /etc/scx_loader.toml` with `default_sched = "scx_lavd"` and `default_mode = "Auto"`, `enable_service scx_loader.service`.
  - GNOME VRR: if `gsettings list-keys org.gnome.mutter` contains `experimental-features`, merge `variable-refresh-rate` and `scale-monitor-framebuffer` into the current list (never drop existing items). Otherwise `note "VRR/escalado: actívalos en Configuración → Pantallas"`.
  - GAMING_LAUNCHERS: `lutris` (repo), `heroic` → `aur_install heroic-games-launcher-bin`.
  - Check that `pipewire-pulse` and `wireplumber` are active (`systemctl --user is-active`). If not: `pkg_install` and `enable_service --user`.
  - `note "Juegos con anticheat de kernel (Valorant, etc.) no funcionan en Linux"`.

- [ ] **Step 1: Failing tests**

```bash
test_desktop_flatpak_off_by_default() { FLATPAK=0; out=$(module_desktop); assert_not_contains "$out" "flatpak"; }
test_desktop_agave() { out=$(module_desktop); assert_contains "$out" "ttf-agave-nerd"; }
test_gaming_sysctl_value() { out=$(module_gaming); assert_contains "$out" "80-gaming.conf"; }
test_gaming_no_launchers_default() { GAMING_LAUNCHERS=""; out=$(module_gaming); assert_not_contains "$out" "lutris"; }
test_gaming_scx() { SCX=1; out=$(module_gaming); assert_contains "$out" "scx_loader"; SCX=0; out=$(module_gaming); assert_not_contains "$out" "scx"; }
test_gaming_vrr_merge() { gsettings(){ case "$1 $3" in "list-keys "*) echo experimental-features;; "get experimental-features") echo "['x11-randr-fractional-scaling']";; esac; }
  out=$(module_gaming); assert_contains "$out" "x11-randr-fractional-scaling"; assert_contains "$out" "variable-refresh-rate"; }
```
- [ ] **Step 2–4: FAIL → implement → PASS**
- [ ] **Step 5: Checkpoint**

---

### Task 7: `modules/shell.sh` (+ `files/` templates)

**Files:**
- Create: `modules/shell.sh`, `files/zshrc-block.zsh`, `files/starship.toml`, `files/fastfetch.jsonc`, `tests/shell_test.sh`

**Interfaces:**
- `module_shell`:
  - Packages: `zsh zsh-completions zsh-autosuggestions zsh-syntax-highlighting zsh-history-substring-search fzf zoxide starship eza bat fastfetch`.
  - Change the shell only if `getent passwd $USER | cut -d: -f7` is not `/usr/bin/zsh`: `run chsh -s /usr/bin/zsh`.
  - `write_block ~/.zshrc "$(cat files/zshrc-block.zsh)"`.
  - Copy `files/starship.toml` to `~/.config/starship.toml` and `files/fastfetch.jsonc` to `~/.config/fastfetch/config.jsonc` with `write_file`, only if the target is missing (never overwrite user edits).
  - Terminal font: if `ptyxis` is installed, set the default profile through `gsettings` (`org.gnome.Ptyxis use-system-font false` + `font-name 'Agave Nerd Font 12'`). If `gnome-terminal` is installed, set its default profile keys (`use-system-font false`, `font 'Agave Nerd Font 12'`). GNOME Console (`kgx`) has no font setting by profile, so set `org.gnome.desktop.interface monospace-font-name 'Agave Nerd Font 12'`. That key applies to Console and is the fallback for the others.
- `files/zshrc-block.zsh` must contain, in this order:
  1. `HISTFILE=~/.zsh_history HISTSIZE=50000 SAVEHIST=50000`.
  2. `setopt SHARE_HISTORY HIST_IGNORE_ALL_DUPS HIST_IGNORE_SPACE HIST_REDUCE_BLANKS INC_APPEND_HISTORY`.
  3. `fpath+=(/usr/share/zsh/site-functions)`, then `autoload -Uz compinit && compinit -d ~/.cache/zcompdump`.
  4. `zstyle ':completion:*' menu select`, the case-insensitive `matcher-list 'm:{a-z}={A-Za-z}'`, `list-colors ${(s.:.)LS_COLORS}` and the `use-cache on` zstyles.
  5. `source <(fzf --zsh)`, `eval "$(zoxide init zsh)"`, `eval "$(starship init zsh)"`.
  6. Aliases guarded by `(( $+commands[eza] ))` and `(( $+commands[bat] ))`: `ls='eza --icons --group-directories-first'`, `ll='eza -l --icons --git'`, `la='eza -la --icons --git'`, `tree='eza --tree --icons'`, `cat='bat --paging=never'`, `grep='grep --color=auto'`.
  7. `source /usr/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh`.
  8. `source /usr/share/zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh`.
  9. `source /usr/share/zsh/plugins/zsh-history-substring-search/zsh-history-substring-search.zsh`, then `bindkey '^[[A' history-substring-search-up` and `bindkey '^[[B' history-substring-search-down`.
  10. fastfetch: `[[ -o interactive && -z $SSH_CONNECTION && $TERM_PROGRAM != vscode ]] && fastfetch`.
  - Each `source` is guarded by `[[ -r file ]]`.
- `files/fastfetch.jsonc`: small logo. Modules: `os kernel cpu gpu memory disk uptime packages`.
- `files/starship.toml`: modules `git_branch git_status nodejs python php cmd_duration status`. Turn off `package`. Keep `add_newline = true`.

- [ ] **Step 1: Failing tests**

```bash
test_shell_block_order() { b=$(cat files/zshrc-block.zsh)
  [[ $(grep -n autosuggestions <<<"$b" | head -1 | cut -d: -f1) -lt $(grep -n syntax-highlighting <<<"$b" | head -1 | cut -d: -f1) ]] || fail
  [[ $(grep -n syntax-highlighting.zsh <<<"$b" | cut -d: -f1) -lt $(grep -n history-substring-search.zsh <<<"$b" | cut -d: -f1) ]] || fail; }
test_shell_block_parses() { zsh -n files/zshrc-block.zsh || fail "zsh syntax"; }
test_shell_rerun_one_block() { HOME=$(mktemp -d); DRY_RUN=0; PACMAN_INSTALLED_CMD="echo zsh fzf"; SUDO=""; chsh(){ :; }; gsettings(){ :; }; pkg_install(){ :; }
  module_shell; module_shell; assert_eq "1" "$(grep -c '>>> arch-postinstall >>>' $HOME/.zshrc)"; }
test_fastfetch_guard() { assert_contains "$(cat files/zshrc-block.zsh)" 'TERM_PROGRAM != vscode'; }
```
- [ ] **Step 2–4: FAIL → implement → PASS.** Then source the block by hand in a throwaway shell: `zsh -ic 'source files/zshrc-block.zsh; echo ok'`. Expected: `ok`, with no errors.
- [ ] **Step 5: Checkpoint**

---

### Task 8: `modules/dev.sh`

**Files:** Create `modules/dev.sh`, `tests/dev_test.sh`

**Interfaces:**
- `module_dev`:
  - Before Docker: if FS=btrfs and `$ROOT/var/lib/docker` does not exist, `run $SUDO btrfs subvolume create /var/lib/docker`. If it exists, leave it.
  - Packages: `docker docker-compose docker-buildx git github-cli ripgrep jq fd fzf bat eza fnm uv`.
  - `/etc/docker/daemon.json` = `{"log-driver":"json-file","log-opts":{"max-size":"10m","max-file":"3"}}`, written only if it is missing.
  - `write_file /etc/sysctl.d/80-dev.conf` per the Global Constraints.
  - Enable `docker.socket`, `add_group docker`, `note "Cierra sesión para usar docker sin sudo (el grupo docker equivale a root)"`.
  - Node: if `fnm list` shows no LTS, `run fnm install --lts` and `run fnm default lts-latest`. Add `eval "$(fnm env --use-on-cd --shell zsh)"` to the zshrc block: this module appends it via a second managed block keyed `dev`. Rule: `write_block` takes an optional 3rd arg `<name>` (default `arch-postinstall`) used in the markers, so this one is `# >>> arch-postinstall:dev >>>`. Update Task 1's function and add a test there.
  - VS Code: `aur_install visual-studio-code-bin`.
  - `set_vscode_font <settings.json>`:
    - Missing file: create `{"editor.fontFamily":"'Agave Nerd Font'","terminal.integrated.fontFamily":"'Agave Nerd Font'"}`.
    - `jq` parses the file: set only the keys that are absent (`jq '.["editor.fontFamily"] //= "…"'`) and write through a temp file + `.bak`.
    - `jq` fails (JSONC): `warn` with the two lines and leave the file untouched.

- [ ] **Step 1: Failing tests**

```bash
test_vscode_font_new_file() { d=$(mktemp -d); DRY_RUN=0; set_vscode_font $d/s.json
  assert_eq "'Agave Nerd Font'" "$(jq -r '.["editor.fontFamily"]' $d/s.json)"; }
test_vscode_font_keeps_user_value() { d=$(mktemp -d); echo '{"editor.fontFamily":"Fira"}' > $d/s.json; DRY_RUN=0
  set_vscode_font $d/s.json; assert_eq "Fira" "$(jq -r '.["editor.fontFamily"]' $d/s.json)"
  assert_eq "'Agave Nerd Font'" "$(jq -r '.["terminal.integrated.fontFamily"]' $d/s.json)"; }
test_vscode_font_jsonc_untouched() { d=$(mktemp -d); printf '{\n // c\n "a":1\n}\n' > $d/s.json; before=$(cat $d/s.json); DRY_RUN=0
  set_vscode_font $d/s.json 2>/dev/null; assert_eq "$before" "$(cat $d/s.json)"; }
test_dev_docker_subvolume() { FS=btrfs; ROOT=$(mktemp -d); out=$(module_dev); assert_contains "$out" "btrfs subvolume create /var/lib/docker"; FS=ext4; out=$(module_dev); assert_not_contains "$out" "subvolume"; }
test_dev_no_php() { out=$(module_dev); assert_not_contains "$out" " php"; assert_not_contains "$out" "composer"; }
```
- [ ] **Step 2–4: FAIL → implement → PASS**
- [ ] **Step 5: Checkpoint**

---

### Task 9: README, full dry-run, real run on the laptop

**Files:** Create `README.md` (Spanish: what it does, usage flags, how the conf works, the systemd-boot rollback warning, anticheat note).

- [ ] **Step 1:** `bash tests/run.sh`. Expected: all PASS. Then `for f in install.sh lib/*.sh modules/*.sh; do bash -n "$f"; done`. Expected: no output. If shellcheck is installed: `shellcheck install.sh lib/*.sh modules/*.sh`. Expected: no errors.
- [ ] **Step 2:** On the laptop: `./install.sh --dry-run`. Expected: GPU `hybrid-amd-nvidia`. Already-installed packages (`steam`, `mangohud`, `nvidia-open-dkms`, `pipewire`, `ttf-agave-nerd`, `zram-generator`, `yay`) do not appear in any `pacman -S` line. No `grub-btrfs`. A note about manual rollback is shown.
- [ ] **Step 3:** The user makes a manual snapshot or backup. Then real run: `./install.sh`. Expected: it finishes with a summary of notes, and the log exists in `~/.local/state/arch-postinstall/`.
- [ ] **Step 4:** Run `./install.sh` again. Expected: no package installs and no file changes (log shows only skips).
- [ ] **Step 5:** After reboot, check:
  - `prime-run glxinfo | grep NVIDIA` (or `vulkaninfo --summary`) shows the RTX.
  - `snapper -c root list` works.
  - `zramctl` shows zram0.
  - `lsmod | grep ntsync`, `sysctl net.ipv4.tcp_congestion_control` (= bbr), `sudo ufw status` (active) and `scxctl get` (lavd) all check out.
  - The boot menu lists linux-lts.
  - A new terminal shows fastfetch, suggestions and Ctrl+R.
- [ ] **Step 6: Checkpoint.** Ask the user whether to `git init` and commit.
