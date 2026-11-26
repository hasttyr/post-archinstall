# shellcheck disable=SC1091
source lib/detect.sh
source modules/base.sh
source modules/snapshots.sh

_mod_setup() {
  DRY_RUN=1; PACMAN_INSTALLED_CMD="printf ''"; SUDO=sudo
  ROOT=$(mktemp -d); mkdir -p "$ROOT/etc"
  printf '#Color\n#ParallelDownloads = 5\n\n#[multilib]\n#Include = /etc/pacman.d/mirrorlist\n' > "$ROOT/etc/pacman.conf"
  CPU=amd GPU=amd LAPTOP=0 FS=btrfs BOOTLOADER=grub ENCRYPTED=0 KERNELS="linux-zen"
  systemctl() { return 1; }
  sudo() { "$@"; }
  _ufw_active() { return 1; }
  _has_yay() { return 0; }
  _is_mountpoint() { return 1; }
}

test_base_reflector_flags() {
  _mod_setup
  out=$(module_base 2>&1)
  assert_contains "$out" "DRY: write $ROOT/etc/xdg/reflector/reflector.conf"
  # The content is written for real in a non-dry run of the helper itself.
  DRY_RUN=0 SUDO=""; mkdir -p "$ROOT/etc/xdg/reflector"; _reflector_conf > /dev/null 2>&1
  c=$(cat "$ROOT/etc/xdg/reflector/reflector.conf" 2> /dev/null) || fail "reflector.conf not written"
  assert_contains "$c" "--protocol https"
  assert_contains "$c" "--age 12"
  assert_contains "$c" "--latest 20"
  assert_contains "$c" "--sort rate"
  assert_contains "$c" "--save /etc/pacman.d/mirrorlist"
}
test_base_lts_and_ufw() {
  _mod_setup
  out=$(module_base 2>&1)
  assert_contains "$out" "linux-lts"
  assert_contains "$out" "ufw --force enable"
  assert_contains "$out" "ufw default deny incoming"
  assert_contains "$out" "80-network.conf"
  assert_contains "$out" "amd-ucode"
}
test_base_ufw_active_skips_enable() {
  _mod_setup; _ufw_active() { return 0; }
  out=$(module_base 2>&1)
  assert_not_contains "$out" "ufw --force enable"
}
test_base_yay_only_when_missing() {
  _mod_setup
  out=$(module_base 2>&1); assert_not_contains "$out" "yay-bin"
  _has_yay() { return 1; }
  out=$(module_base 2>&1); assert_contains "$out" "yay-bin.git"; assert_contains "$out" "makepkg -si --noconfirm"
}
test_base_zram_only_if_absent() {
  _mod_setup
  out=$(module_base 2>&1); assert_contains "$out" "DRY: write $ROOT/etc/systemd/zram-generator.conf"
  mkdir -p "$ROOT/etc/systemd"; : > "$ROOT/etc/systemd/zram-generator.conf"
  out=$(module_base 2>&1); assert_not_contains "$out" "zram-generator.conf"
}
test_base_pacman_conf_idempotent() {
  _mod_setup; DRY_RUN=0 SUDO=""
  _base_pacman_conf > /dev/null 2>&1 || fail "first run reported no change"
  c1=$(cat "$ROOT/etc/pacman.conf")
  grep -qx 'Color' "$ROOT/etc/pacman.conf" || fail "Color not enabled"
  assert_contains "$c1" "ParallelDownloads = 10"
  assert_eq 1 "$(grep -c '^\[multilib\]$' "$ROOT/etc/pacman.conf")"
  assert_eq 1 "$(grep -c '^Include = /etc/pacman.d/mirrorlist$' "$ROOT/etc/pacman.conf")"
  _base_pacman_conf > /dev/null 2>&1 && fail "second run reported a change"
  assert_eq "$c1" "$(cat "$ROOT/etc/pacman.conf")"
}
test_base_syu_runs_after_conf_edit() {
  _mod_setup
  out=$(module_base 2>&1)
  assert_contains "$out" "DRY: sudo pacman -Syu --noconfirm"
  assert_not_contains "$out" "pacman -Sy "
  [[ "$out" == *"sed -i"*"pacman -Syu"* ]] || fail "sed must precede -Syu"
}

test_snapshots_existing_mount() {
  _mod_setup; _is_mountpoint() { return 0; }; BOOTLOADER=systemd-boot
  out=$(module_snapshots 2>&1)
  assert_contains "$out" "DRY: sudo umount $ROOT/.snapshots"
  assert_contains "$out" "DRY: sudo btrfs subvolume delete $ROOT/.snapshots"
  assert_contains "$out" "snapper -c root create-config /"
  assert_contains "$out" "chmod 750 $ROOT/.snapshots"
  assert_contains "$out" "TIMELINE_LIMIT_HOURLY=5"
  order=$(grep '^DRY:' <<< "$out" | grep -oE 'umount|rmdir|create-config|subvolume delete|mkdir|mount -a|chmod 750' | paste -sd,)
  assert_eq "umount,rmdir,create-config,subvolume delete,mkdir,mount -a,chmod 750" "$order"
}
test_snapshots_failure_stops_sequence() {
  _mod_setup; _is_mountpoint() { return 0; }; DRY_RUN=0 SUDO=""
  : > "$ROOT/calls"
  run() { echo "$*" >> "$ROOT/calls"; [[ "$*" != umount* ]]; }
  pkg_install() { :; }; enable_service() { :; }
  module_snapshots > "$ROOT/out" 2>&1 && fail "expected non-zero return"
  assert_contains "$(cat "$ROOT/out")" "umount"
  calls=$(cat "$ROOT/calls")
  assert_contains "$calls" "umount"
  assert_not_contains "$calls" "create-config"
  assert_not_contains "$calls" "subvolume delete"
}
test_snapshots_no_mount_just_create() {
  _mod_setup
  out=$(module_snapshots 2>&1)
  assert_contains "$out" "create-config /"
  assert_not_contains "$out" "umount"
}
test_snapshots_configured_skips_create() {
  _mod_setup; mkdir -p "$ROOT/etc/snapper/configs"; : > "$ROOT/etc/snapper/configs/root"; _is_mountpoint() { return 0; }
  out=$(module_snapshots 2>&1)
  assert_not_contains "$out" "create-config"
  assert_contains "$out" "set-config"
  assert_not_contains "$out" "umount"
}
test_snapshots_sdboot_no_grub_btrfs() {
  _mod_setup; BOOTLOADER=systemd-boot
  out=$(module_snapshots 2>&1); assert_not_contains "$out" "grub-btrfs"
}
test_snapshots_grub() {
  _mod_setup; BOOTLOADER=grub
  out=$(module_snapshots 2>&1); assert_contains "$out" "grub-btrfs"; assert_contains "$out" "grub-btrfsd"
}
test_snapshots_limine() {
  _mod_setup; BOOTLOADER=limine
  out=$(module_snapshots 2>&1); assert_contains "$out" "yay -S --needed --noconfirm limine-snapper-sync"
}
test_snapshots_not_btrfs() {
  _mod_setup; FS=ext4
  out=$(module_snapshots 2>&1); assert_not_contains "$out" "DRY:"
}
