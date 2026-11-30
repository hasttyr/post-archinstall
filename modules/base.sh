# Base system module: pacman, microcode, mirrors, zram, firewall, sysctl, yay.
# Sourced by install.sh; entry point is module_base.
# @order 10
# @menu Base del sistema

# State queries (test seams). They never mutate anything.
# module_base_done: what other modules need from base (yay and multilib) is already there.
module_base_done() { _has_yay && grep -qx '\[multilib\]' "$ROOT/etc/pacman.conf" 2> /dev/null; }
_ufw_active() {
  local -a sudo_n=()
  # shellcheck disable=SC2206 # $SUDO is "" or a command plus its flags
  [[ -n "$SUDO" ]] && sudo_n=($SUDO -n)
  "${sudo_n[@]}" ufw status 2> /dev/null | grep -q '^Status: active'
}

# Uncomment Color, ParallelDownloads and [multilib]. Returns 0 only if it changed something.
_base_pacman_conf() {
  local conf="$ROOT/etc/pacman.conf" changed=1
  if grep -q '^#Color$' "$conf" 2> /dev/null; then
    run $SUDO sed -i 's/^#Color$/Color/' "$conf"; changed=0
  fi
  if grep -q '^#ParallelDownloads' "$conf" 2> /dev/null; then
    run $SUDO sed -i 's/^#ParallelDownloads.*/ParallelDownloads = 10/' "$conf"; changed=0
  fi
  if grep -q '^#\[multilib\]$' "$conf" 2> /dev/null; then
    run $SUDO sed -i '/^#\[multilib\]$/,/^#Include = \/etc\/pacman.d\/mirrorlist$/ s/^#//' "$conf"; changed=0
  fi
  return $changed
}

_reflector_conf() {
  write_file "$ROOT/etc/xdg/reflector/reflector.conf" \
    "--protocol https
--age 12
--latest 20
--sort rate
--save /etc/pacman.d/mirrorlist" sudo
}

_base_yay() {
  _has_yay && return 0
  pkg_install base-devel git
  local tmp="<tmpdir>"
  [[ "$DRY_RUN" == 1 ]] || tmp=$(mktemp -d)
  run git clone https://aur.archlinux.org/yay-bin.git "$tmp/yay-bin"
  run bash -c 'cd "$1" && makepkg -si --noconfirm' _ "$tmp/yay-bin"
}

# On UKI systems (/etc/kernel/cmdline) mkinitcpio's default linux-lts preset builds no UKI,
# so systemd-boot would not list it. Derive the preset from an installed kernel's UKI preset.
_base_lts_preset() {
  local d="$ROOT/etc/mkinitcpio.d" k cur
  _priv sudo test -e "$ROOT/etc/kernel/cmdline" || return 0
  _priv sudo test -e "$d/linux-lts.preset" && return 0
  for k in $KERNELS; do
    [[ "$k" == linux-lts ]] && continue
    cur=$(_current "$d/$k.preset" sudo) || continue
    grep -q '^default_uki=' <<< "$cur" || continue
    write_file "$d/linux-lts.preset" "${cur//"$k"/linux-lts}" sudo
    return
  done
  return 0
}

# systemd-boot with plain loader entries (archinstall default): linux-lts gets no entry
# on its own, so derive one from an installed kernel's non-fallback entry.
_base_lts_entry() {
  local dst="$ROOT/boot/loader/entries/linux-lts.conf" f cur k
  [[ "$BOOTLOADER" == systemd-boot ]] || return 0
  _priv sudo test -e "$ROOT/etc/kernel/cmdline" && return 0
  local -a files=()
  mapfile -t files < <(_loader_entries)
  for f in "${files[@]}"; do
    cur=$(_current "$f" sudo) || continue
    grep -Eq '^linux[[:space:]]+/vmlinuz-linux-lts[[:space:]]*$' <<< "$cur" && return 0
  done
  for f in "${files[@]}"; do
    cur=$(_current "$f" sudo) || continue
    for k in $KERNELS; do
      [[ "$k" == linux-lts ]] && continue
      grep -Eq "^linux[[:space:]]+/vmlinuz-${k}[[:space:]]*\$" <<< "$cur" || continue
      grep -q "/initramfs-$k\.img" <<< "$cur" || continue
      write_file "$dst" "$(sed -E "s|/vmlinuz-${k}[[:space:]]*\$|/vmlinuz-linux-lts|; s|/initramfs-$k\.img|/initramfs-linux-lts.img|; s|\($k\)|(linux-lts)|" <<< "$cur")" sudo
      return
    done
  done
  return 0
}

# Secure Boot state (test seams).
_sb_enabled() {
  local v
  v=$(od -An -t u1 -j4 -N1 "$ROOT"/sys/firmware/efi/efivars/SecureBoot-* 2> /dev/null) || return 1
  [[ ${v// /} == 1 ]]
}
_sb_has_keys() { _priv sudo test -d "$ROOT/var/lib/sbctl/keys"; }
# _base_secureboot: with existing sbctl keys, sign only what comes from pacman-owned /usr sources,
# never files already on the ESP. Enrolling keys stays manual (firmware setup mode).
_base_secureboot() {
  local sdb=$ROOT/usr/lib/systemd/boot/efi/systemd-bootx64.efi
  [[ ${SECUREBOOT-} == shim ]] && return 0 # handled by _base_shim, after yay exists
  if ! _sb_has_keys; then
    _sb_enabled && note "Secure Boot está activo pero sbctl no tiene claves: pon el firmware en Setup Mode y ejecuta sudo sbctl create-keys && sudo sbctl enroll-keys -m (sin Setup Mode: SECUREBOOT=\"shim\" en host.conf, ver README)"
    return 0
  fi
  pkg_install sbctl || return 1
  if [[ "$BOOTLOADER" == systemd-boot ]]; then
    # bootctl prefers the .signed file; sbctl's pacman hook re-signs it on systemd updates.
    run $SUDO sbctl sign -s -o "$sdb.signed" "$sdb" || return 1
    run $SUDO bootctl install || return 1
  else
    note "Secure Boot con $BOOTLOADER: firma el gestor de arranque a mano (ver Arch Wiki, Unified Extensible Firmware Interface/Secure Boot); GRUB necesita grub-install con --disable-shim-lock"
  fi
  # Rebuilt from /usr; sbctl's mkinitcpio post hook signs each kernel and UKI.
  run $SUDO mkinitcpio -P
}

# Shim state queries (test seams). They never mutate anything.
_esp_path() { $SUDO bootctl --print-esp-path 2> /dev/null; }
# _esp_disk_part <esp>: print "<disk> <partition number>" of the partition mounted at esp.
_esp_disk_part() {
  local src disk part
  src=$(findmnt -no SOURCE "$1" 2> /dev/null) || return 1
  disk=$(lsblk -no PKNAME "$src" 2> /dev/null | head -n1)
  part=$(cat "/sys/class/block/${src##*/}/partition" 2> /dev/null)
  [[ -n ${disk// /} && -n $part ]] || return 1
  printf '/dev/%s %s\n' "${disk// /}" "$part"
}
# _shim_file <name>: path of that file in the installed shim-signed-bin package.
_shim_file() { pacman -Qlq shim-signed-bin 2> /dev/null | grep -m1 "/$1\$"; }
_efi_entries() { $SUDO efibootmgr 2> /dev/null; }
_efi_has_sbat() { objdump -h "$1" 2> /dev/null | grep -q '[[:space:]]\.sbat[[:space:]]'; }
_mok_state() { $SUDO mokutil --test-key "$1" 2>&1; }

SHIM_LOADER='\EFI\arch-shim\shimx64.efi'
SHIM_LABEL='Arch Linux (shim)'

# _shim_boot_first <efibootmgr output>: put the existing shim entry first in BootOrder.
# Returns 2 when there is no shim entry.
_shim_boot_first() {
  local num order rest
  num=$(grep -iF 'arch-shim\shimx64.efi' <<< "$1" | grep -oE '^Boot[0-9A-Fa-f]{4}' | head -n1)
  num=${num#Boot}
  [[ -n $num ]] || return 2
  order=$(sed -n 's/^BootOrder: *//p' <<< "$1")
  [[ ${order%%,*} == "$num" ]] && return 0
  rest=$(tr ',' '\n' <<< "$order" | grep -vixF "$num" | paste -sd,)
  run $SUDO efibootmgr -o "$num${rest:+,$rest}"
}

# _base_shim: Secure Boot without firmware Setup Mode. The firmware trusts shim (signed by
# Microsoft); shim trusts the sbctl db key, enrolled as a MOK. Chain:
# firmware -> shimx64.efi -> grubx64.efi (systemd-boot signed with the db key) -> signed UKIs.
# sbctl keeps grubx64.efi (saved with -s) and the UKIs (mkinitcpio post hook) signed.
_base_shim() {
  local sdb=$ROOT/usr/lib/systemd/boot/efi/systemd-bootx64.efi esp dir f src der state entries dp disk part rc
  local -a hook=()
  pkg_install sbctl mokutil efibootmgr || return 1
  aur_install shim-signed-bin || return 1
  esp=$(_esp_path)
  if [[ -z $esp ]]; then
    FAILED_CMD="bootctl --print-esp-path"
    warn "No se encontró la partición EFI (bootctl --print-esp-path)"
    return 1
  fi
  # shim >= 15.4 refuses a second stage without an SBAT section.
  if [[ "$DRY_RUN" != 1 ]] && ! _efi_has_sbat "$sdb"; then
    FAILED_CMD="objdump -h $sdb"
    warn "systemd-boot no tiene sección SBAT y shim lo rechazaría; no se configura shim"
    return 1
  fi
  dir=$ROOT$esp/EFI/arch-shim
  # fbx64.efi is left out on purpose: shim only uses it from EFI/BOOT.
  for f in shimx64.efi mmx64.efi; do
    src=$(_shim_file "$f")
    if [[ -z $src ]]; then
      if [[ "$DRY_RUN" != 1 ]]; then
        FAILED_CMD="pacman -Qlq shim-signed-bin"
        warn "shim-signed-bin no contiene $f"
        return 1
      fi
      src="<shim-signed-bin>/$f"
    fi
    _priv sudo cmp -s "$src" "$dir/$f" || run $SUDO install -Dm644 "$src" "$dir/$f" || return 1
    hook+=("install -m644 $src $esp/EFI/arch-shim/$f")
  done
  _priv sudo test -d "$ROOT/etc/pacman.d/hooks" || run $SUDO mkdir -p "$ROOT/etc/pacman.d/hooks" || return 1
  write_file "$ROOT/etc/pacman.d/hooks/zz-arch-shim.hook" "[Trigger]
Type = Package
Operation = Install
Operation = Upgrade
Target = shim-signed-bin

[Action]
Description = Copying shim to the EFI system partition...
When = PostTransaction
Exec = /usr/bin/sh -c '${hook[0]} && ${hook[1]}'" sudo || return 1

  # The keys are never enrolled in the firmware here: no Setup Mode needed.
  _sb_has_keys || run $SUDO sbctl create-keys || return 1
  # shim loads grubx64.efi from its own directory; -s lets sbctl's pacman hook re-sign it.
  run $SUDO sbctl sign -s -o "$dir/grubx64.efi" "$sdb" || return 1
  run $SUDO mkinitcpio -P || return 1
  # shellcheck disable=SC2086 # $SUDO is "" or "sudo": must split
  soft_run $SUDO sbctl verify

  der="<mok.der>"
  [[ "$DRY_RUN" == 1 ]] || der=$(mktemp --suffix=.der) || return 1
  run $SUDO openssl x509 -in "$ROOT/var/lib/sbctl/keys/db/db.pem" -outform DER -out "$der" || return 1
  state=""
  [[ "$DRY_RUN" == 1 ]] || state=$(_mok_state "$der")
  if [[ $state != *"is already enrolled"* && $state != *"already in the enrollment request"* ]]; then
    log "mokutil pide una contraseña de un solo uso: la escribirás otra vez en MokManager al reiniciar"
    run $SUDO mokutil --import "$der" || { [[ "$DRY_RUN" == 1 ]] || rm -f "$der"; return 1; }
    note "Secure Boot (shim): reinicia; en la pantalla azul de MokManager elige Enroll MOK > Continue > Yes, escribe la contraseña de mokutil y elige Reboot. Después activa Secure Boot en la BIOS y comprueba con: mokutil --sb-state"
  fi
  [[ "$DRY_RUN" == 1 ]] || rm -f "$der"

  entries=$(_efi_entries)
  _shim_boot_first "$entries" && rc=0 || rc=$?
  [[ $rc == 1 ]] && return 1
  if [[ $rc == 2 ]]; then
    dp=$(_esp_disk_part "$esp")
    read -r disk part <<< "$dp"
    if [[ -z $disk || -z $part ]]; then
      FAILED_CMD="findmnt -no SOURCE $esp"
      warn "No se pudo averiguar el disco y la partición de $esp"
      return 1
    fi
    run $SUDO efibootmgr --create --disk "$disk" --part "$part" --loader "$SHIM_LOADER" --label "$SHIM_LABEL" || return 1
    # efibootmgr puts a new entry first; make sure of it on real runs.
    [[ "$DRY_RUN" == 1 ]] || _shim_boot_first "$(_efi_entries)" || return 1
  fi
  note "Secure Boot (shim): sbctl verify marca shimx64.efi y mmx64.efi como no firmados; es normal (los firma Microsoft). No los firmes con sbctl"
}

module_base() {
  case ${SECUREBOOT-} in
    "") ;;
    shim)
      if [[ "$BOOTLOADER" != systemd-boot ]]; then
        FAILED_CMD="SECUREBOOT=shim"
        warn "SECUREBOOT=shim solo funciona con systemd-boot (bootloader: $BOOTLOADER)"
        return 1
      fi
      ;;
    *)
      FAILED_CMD="SECUREBOOT=$SECUREBOOT"
      warn "Valor no válido de SECUREBOOT: \"$SECUREBOOT\" (usa \"\" o \"shim\")"
      return 1
      ;;
  esac
  log "Configurando sistema base..."
  _base_pacman_conf
  run $SUDO pacman -Syu --noconfirm
  [[ "$CPU" == intel || "$CPU" == amd ]] && pkg_install "${CPU}-ucode"
  pkg_install reflector pacman-contrib zram-generator fwupd man-db man-pages

  _reflector_conf
  enable_service reflector.timer
  enable_service paccache.timer
  enable_service fstrim.timer

  [[ -e "$ROOT/etc/systemd/zram-generator.conf" ]] || write_file "$ROOT/etc/systemd/zram-generator.conf" \
    "[zram0]
zram-size = ram / 2
compression-algorithm = zstd" sudo
  enable_service systemd-oomd.service
  enable_service systemd-timesyncd.service

  _base_lts_preset || return 1
  local had_lts=0
  is_installed linux-lts && had_lts=1
  pkg_install linux-lts linux-lts-headers || return 1
  _base_lts_entry || return 1
  [[ $had_lts == 0 && "$BOOTLOADER" == grub ]] && run $SUDO grub-mkconfig -o /boot/grub/grub.cfg
  note "Kernel de respaldo: elige linux-lts en el menú de arranque si algo falla"
  _base_secureboot || return 1

  pkg_install ufw
  if ! _ufw_active; then
    run $SUDO ufw default deny incoming
    run $SUDO ufw default allow outgoing
    run $SUDO ufw --force enable
    note "ufw bloquea Steam Remote Play y las transferencias LAN de Steam (puertos 27031-27036); ábrelos con ufw si los usas"
  fi
  enable_service ufw.service

  write_file "$ROOT/etc/sysctl.d/80-network.conf" \
    "net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr" sudo

  _base_yay || return 1
  # Needs yay for shim-signed-bin (AUR), so it runs last.
  [[ ${SECUREBOOT-} == shim ]] && { _base_shim || return 1; }
  return 0
}
