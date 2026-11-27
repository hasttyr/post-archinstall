# Base system module: pacman, microcode, mirrors, zram, firewall, sysctl, yay.
# Sourced by install.sh; entry point is module_base.

# State queries (test seams). They never mutate anything.
_ufw_active() {
  local -a s=(); [[ -n "$SUDO" ]] && s=($SUDO -n)
  "${s[@]}" ufw status 2> /dev/null | grep -q '^Status: active'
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
      grep -Eq "^linux[[:space:]]+/vmlinuz-$k[[:space:]]*\$" <<< "$cur" || continue
      grep -q "/initramfs-$k\.img" <<< "$cur" || continue
      write_file "$dst" "$(sed -E "s|/vmlinuz-$k[[:space:]]*\$|/vmlinuz-linux-lts|; s|/initramfs-$k\.img|/initramfs-linux-lts.img|; s|\($k\)|(linux-lts)|" <<< "$cur")" sudo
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
  if ! _sb_has_keys; then
    _sb_enabled && note "Secure Boot está activo pero sbctl no tiene claves: pon el firmware en Setup Mode y ejecuta sudo sbctl create-keys && sudo sbctl enroll-keys -m"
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

module_base() {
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

  _base_yay
}
