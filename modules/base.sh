# Base system module: pacman, microcode, mirrors, zram, firewall, sysctl, yay.
# Sourced by install.sh; entry point is module_base.

# State queries (test seams). They never mutate anything.
_ufw_active() {
  local -a s=(); [[ -n "$SUDO" ]] && s=($SUDO -n)
  "${s[@]}" ufw status 2> /dev/null | grep -q '^Status: active'
}
_has_yay() { command -v yay > /dev/null 2>&1; }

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

module_base() {
  log "Configurando sistema base..."
  _base_pacman_conf
  run $SUDO pacman -Syu --noconfirm
  [[ "$CPU" == intel || "$CPU" == amd ]] && pkg_install "${CPU}-ucode"
  pkg_install reflector pacman-contrib zram-generator fwupd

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

  pkg_install linux-lts linux-lts-headers
  note "Kernel de respaldo: elige linux-lts en el menú de arranque si algo falla"

  pkg_install ufw
  if ! _ufw_active; then
    run $SUDO ufw default deny incoming
    run $SUDO ufw default allow outgoing
    run $SUDO ufw --force enable
  fi
  enable_service ufw.service

  write_file "$ROOT/etc/sysctl.d/80-network.conf" \
    "net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr" sudo

  _base_yay
}
