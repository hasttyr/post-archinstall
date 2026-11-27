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
_uki_root() {
  mkdir -p "$ROOT/etc/kernel" "$ROOT/etc/mkinitcpio.d"
  echo "root=UUID=1 rw rootflags=subvol=@" > "$ROOT/etc/kernel/cmdline"
  cp tests/fixtures/mkinitcpio/linux-zen.preset "$ROOT/etc/mkinitcpio.d/linux-zen.preset"
}
test_base_lts_uki_preset_written() {
  _mod_setup; _uki_root; DRY_RUN=0 SUDO=""
  _base_lts_preset > /dev/null 2>&1
  p=$(cat "$ROOT/etc/mkinitcpio.d/linux-lts.preset") || fail "lts preset not written"
  assert_contains "$p" 'default_uki="/boot/EFI/Linux/arch-linux-lts.efi"'
  assert_contains "$p" 'ALL_kver="/boot/vmlinuz-linux-lts"'
  assert_contains "$p" 'fallback_uki="/boot/EFI/Linux/arch-linux-lts-fallback.efi"'
  assert_not_contains "$p" "linux-zen"
}
test_base_lts_uki_preset_before_install() {
  _mod_setup; _uki_root
  out=$(module_base 2>&1)
  [[ "$out" == *"DRY: write $ROOT/etc/mkinitcpio.d/linux-lts.preset"*"linux-lts linux-lts-headers"* ]] \
    || fail "preset must be written before installing linux-lts"
}
test_base_lts_preset_no_cmdline() {
  _mod_setup; _uki_root; rm "$ROOT/etc/kernel/cmdline"; DRY_RUN=0 SUDO=""
  _base_lts_preset > /dev/null 2>&1
  [[ ! -e "$ROOT/etc/mkinitcpio.d/linux-lts.preset" ]] || fail "preset written without cmdline"
}
test_base_lts_preset_existing_untouched() {
  _mod_setup; _uki_root; DRY_RUN=0 SUDO=""
  echo "mine" > "$ROOT/etc/mkinitcpio.d/linux-lts.preset"
  _base_lts_preset > /dev/null 2>&1
  assert_eq "mine" "$(cat "$ROOT/etc/mkinitcpio.d/linux-lts.preset")"
}
test_base_ufw_note_steam_ports() {
  _mod_setup; NOTES=()
  module_base > "$ROOT/out" 2>&1
  assert_contains "${NOTES[*]}" "27031-27036"
}
test_snapshots_sdboot_note_points_to_readme() {
  _mod_setup; BOOTLOADER=systemd-boot; NOTES=()
  module_snapshots > "$ROOT/out" 2>&1
  assert_contains "${NOTES[*]}" "README"
  assert_not_contains "${NOTES[*]}" "snapper rollback"
  assert_not_contains "${NOTES[*]}" "menú del cargador"
}
test_snapshots_set_config_failure_stops() {
  _mod_setup; mkdir -p "$ROOT/etc/snapper/configs"; : > "$ROOT/etc/snapper/configs/root"
  DRY_RUN=0 SUDO=""; : > "$ROOT/calls"
  run() { echo "$*" >> "$ROOT/calls"; [[ "$*" != *set-config* ]]; }
  pkg_install() { :; }; enable_service() { echo "enable $*" >> "$ROOT/calls"; }
  module_snapshots > /dev/null 2>&1 && fail "expected non-zero return"
  assert_not_contains "$(cat "$ROOT/calls")" "enable"
}
_sdboot_root() {
  BOOTLOADER=systemd-boot KERNELS=linux; DRY_RUN=0 SUDO=""
  mkdir -p "$ROOT/boot/loader/entries"
  printf 'title Arch Linux (linux)\nlinux /vmlinuz-linux\ninitrd /amd-ucode.img\ninitrd /initramfs-linux.img\noptions root=UUID=1 rw rootflags=subvol=@\n' \
    > "$ROOT/boot/loader/entries/2026_linux.conf"
  printf 'title Arch Linux (linux-fallback)\nlinux /vmlinuz-linux\ninitrd /initramfs-linux-fallback.img\noptions root=UUID=1 rw\n' \
    > "$ROOT/boot/loader/entries/2026_linux-fallback.conf"
}
test_base_lts_loader_entry_written() {
  _mod_setup; _sdboot_root
  _base_lts_entry > /dev/null 2>&1
  e=$(cat "$ROOT/boot/loader/entries/linux-lts.conf") || fail "lts entry not written"
  assert_contains "$e" "title Arch Linux (linux-lts)"
  assert_contains "$e" "linux /vmlinuz-linux-lts"
  assert_contains "$e" "initrd /amd-ucode.img"
  assert_contains "$e" "initrd /initramfs-linux-lts.img"
  assert_contains "$e" "options root=UUID=1 rw rootflags=subvol=@"
  assert_not_contains "$e" "fallback"
}
test_base_lts_loader_entry_skipped_when_present() {
  _mod_setup; _sdboot_root
  printf 'linux /vmlinuz-linux-lts\n' > "$ROOT/boot/loader/entries/2026_linux-lts.conf"
  _base_lts_entry > /dev/null 2>&1
  [[ ! -e "$ROOT/boot/loader/entries/linux-lts.conf" ]] || fail "must not duplicate an existing lts entry"
}
test_base_lts_loader_entry_skipped_on_uki() {
  _mod_setup; _sdboot_root; mkdir -p "$ROOT/etc/kernel"; echo "root=UUID=1" > "$ROOT/etc/kernel/cmdline"
  _base_lts_entry > /dev/null 2>&1
  [[ ! -e "$ROOT/boot/loader/entries/linux-lts.conf" ]] || fail "UKI systems need no loader entry"
}
test_base_grub_regen_after_lts() {
  _mod_setup
  out=$(module_base 2>&1)
  [[ "$out" == *"linux-lts linux-lts-headers"*"grub-mkconfig -o /boot/grub/grub.cfg"* ]] \
    || fail "grub.cfg must be regenerated after installing linux-lts"
}
test_base_man_pages() { _mod_setup; out=$(module_base 2>&1); assert_contains "$out" "man-db man-pages"; }
_sb_root() {
  mkdir -p "$ROOT/var/lib/sbctl/keys" "$ROOT/boot/EFI/Linux" "$ROOT/boot/EFI/systemd" "$ROOT/boot/EFI/BOOT" \
    "$ROOT/boot/EFI/Microsoft/Boot" "$ROOT/boot/EFI/GRUB"
  touch "$ROOT/boot/EFI/Linux/arch-linux-zen.efi" "$ROOT/boot/EFI/systemd/systemd-bootx64.efi" \
    "$ROOT/boot/vmlinuz-linux-zen" "$ROOT/boot/EFI/Microsoft/Boot/bootmgfw.efi" "$ROOT/boot/EFI/GRUB/grubx64.efi"
  echo "systemd-boot" > "$ROOT/boot/EFI/BOOT/BOOTX64.EFI"
}
test_base_secureboot_signs_with_keys() {
  _mod_setup; _sb_enabled() { return 1; }; _sb_root; out=$(module_base 2>&1)
  assert_contains "$out" "pacman -S --needed --noconfirm sbctl"
  assert_contains "$out" "DRY: sudo sbctl sign -s $ROOT/boot/EFI/Linux/arch-linux-zen.efi"
  assert_contains "$out" "DRY: sudo sbctl sign -s $ROOT/boot/EFI/systemd/systemd-bootx64.efi"
  assert_contains "$out" "DRY: sudo sbctl sign -s $ROOT/boot/EFI/BOOT/BOOTX64.EFI"
  assert_contains "$out" "DRY: sudo sbctl sign -s $ROOT/boot/vmlinuz-linux-zen"
  assert_contains "$out" "DRY: sudo sbctl sign -s $ROOT/boot/EFI/GRUB/grubx64.efi"
  assert_not_contains "$out" "Microsoft"
}
test_base_secureboot_foreign_fallback_skipped() {
  _mod_setup; _sb_enabled() { return 1; }; _sb_root; echo "MS" > "$ROOT/boot/EFI/BOOT/BOOTX64.EFI"
  out=$(module_base 2>&1); assert_not_contains "$out" "BOOTX64"
}
test_base_secureboot_nothing_without_keys() {
  _mod_setup; _sb_enabled() { return 1; }; out=$(module_base 2>&1)
  assert_not_contains "$out" "sbctl"
}
test_base_secureboot_enabled_without_keys_notes() {
  _mod_setup; _sb_enabled() { return 0; }; module_base > /dev/null 2>&1
  assert_contains "${NOTES[*]}" "sbctl"
}
