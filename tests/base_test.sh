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
test_base_secureboot_signs_from_usr() {
  _mod_setup; BOOTLOADER=systemd-boot; _sb_enabled() { return 1; }; mkdir -p "$ROOT/var/lib/sbctl/keys"
  out=$(module_base 2>&1)
  assert_contains "$out" "pacman -S --needed --noconfirm sbctl"
  assert_contains "$out" "DRY: sudo sbctl sign -s -o $ROOT/usr/lib/systemd/boot/efi/systemd-bootx64.efi.signed $ROOT/usr/lib/systemd/boot/efi/systemd-bootx64.efi"
  assert_contains "$out" "DRY: sudo bootctl install"
  assert_contains "$out" "DRY: sudo mkinitcpio -P"
  assert_not_contains "$out" "sign -s $ROOT/boot"
}
test_base_secureboot_grub_manual() {
  _mod_setup; BOOTLOADER=grub; _sb_enabled() { return 1; }; mkdir -p "$ROOT/var/lib/sbctl/keys"
  module_base > /dev/null 2>&1; assert_contains "${NOTES[*]}" "GRUB"
}
test_base_secureboot_nothing_without_keys() {
  _mod_setup; _sb_enabled() { return 1; }; out=$(module_base 2>&1)
  assert_not_contains "$out" "sbctl"
}
test_base_secureboot_enabled_without_keys_notes() {
  _mod_setup; _sb_enabled() { return 0; }; module_base > /dev/null 2>&1
  assert_contains "${NOTES[*]}" "sbctl"
}

# --- Secure Boot via shim (SECUREBOOT=shim) ---
# _efi_fixture <name>: literal efibootmgr outputs (backslashes kept as-is).
_efi_fixture() {
  case $1 in
    none) cat << 'OUT'
BootCurrent: 0000
BootOrder: 0000,0001
Boot0000* Linux Boot Manager	HD(1,GPT,x)/\EFI\systemd\systemd-bootx64.efi
Boot0001* UEFI USB
OUT
    ;;
    first) cat << 'OUT'
BootOrder: 0003,0000
Boot0000* Linux Boot Manager	HD(1,GPT,x)/\EFI\systemd\systemd-bootx64.efi
Boot0003* Arch Linux (shim)	HD(1,GPT,x)/\EFI\arch-shim\shimx64.efi
OUT
    ;;
    second) cat << 'OUT'
BootOrder: 0000,0003,0001
Boot0000* Linux Boot Manager	HD(1,GPT,x)/\EFI\systemd\systemd-bootx64.efi
Boot0003* Arch Linux (shim)	HD(1,GPT,x)/File(\EFI\ARCH-SHIM\SHIMX64.EFI)
Boot0001* UEFI USB
OUT
    ;;
    created) cat << 'OUT'
BootOrder: 0000,0004
Boot0000* Linux Boot Manager	HD(1,GPT,x)/\EFI\systemd\systemd-bootx64.efi
Boot0004* Arch Linux (shim)	HD(1,GPT,x)/\EFI\arch-shim\shimx64.efi
OUT
    ;;
  esac
}
_shim_setup() {
  _mod_setup; BOOTLOADER=systemd-boot SECUREBOOT=shim
  _sb_has_keys() { return 1; }
  _esp_path() { echo /boot; }
  _esp_disk_part() { echo "/dev/nvme0n1 1"; }
  _shim_file() { echo "/usr/share/shim-signed/$1"; }
  _efi_entries() { _efi_fixture none; }
  _efi_has_sbat() { return 0; }
  _mok_state() { echo "/tmp/mok.der is not enrolled"; }
}
SHIM_DIR_REL=/boot/EFI/arch-shim
test_shim_fixture_has_literal_backslashes() {
  assert_contains "$(_efi_fixture first)" 'arch-shim\shimx64.efi'
}
test_shim_dry_run_full_flow() {
  _shim_setup; NOTES=()
  module_base > "$ROOT/out" 2>&1 || fail "module_base failed: $(cat "$ROOT/out")"
  out=$(cat "$ROOT/out")
  local d="$ROOT$SHIM_DIR_REL"
  assert_contains "$out" "DRY: sudo pacman -S --needed --noconfirm sbctl mokutil efibootmgr"
  assert_contains "$out" "DRY: yay -S --needed --noconfirm shim-signed-bin"
  assert_contains "$out" "DRY: sudo sbctl create-keys"
  assert_contains "$out" "DRY: sudo install -Dm644 /usr/share/shim-signed/shimx64.efi $d/shimx64.efi"
  assert_contains "$out" "DRY: sudo install -Dm644 /usr/share/shim-signed/mmx64.efi $d/mmx64.efi"
  assert_contains "$out" "DRY: sudo sbctl sign -s -o $d/grubx64.efi $ROOT/usr/lib/systemd/boot/efi/systemd-bootx64.efi"
  assert_contains "$out" "DRY: sudo mkinitcpio -P"
  assert_contains "$out" "DRY: sudo mokutil --import"
  assert_contains "$out" 'DRY: sudo efibootmgr --create --disk /dev/nvme0n1 --part 1 --loader \EFI\arch-shim\shimx64.efi --label Arch Linux (shim)'
  assert_contains "$out" "DRY: write $ROOT/etc/pacman.d/hooks/zz-arch-shim.hook"
  assert_not_contains "$out" "bootctl install"
  assert_not_contains "$out" "enroll-keys"
  assert_not_contains "$out" "fbx64"
  assert_not_contains "$out" "efibootmgr -o"
  order=$(grep '^DRY:' <<< "$out" | grep -oE 'yay -S|create-keys|sbctl sign|mkinitcpio -P|mokutil --import|efibootmgr --create' | paste -sd,)
  assert_eq "yay -S,create-keys,sbctl sign,mkinitcpio -P,mokutil --import,efibootmgr --create" "$order"
  assert_contains "${NOTES[*]}" "MokManager"
}
test_shim_keys_present_no_create() {
  _shim_setup; _sb_has_keys() { return 0; }; out=$(module_base 2>&1)
  assert_not_contains "$out" "create-keys"
  assert_not_contains "$out" "bootctl install"
  assert_not_contains "$out" "systemd-bootx64.efi.signed"
}
test_shim_entry_first_untouched() {
  _shim_setup; _efi_entries() { _efi_fixture first; }
  out=$(module_base 2>&1)
  assert_not_contains "$out" "efibootmgr --create"
  assert_not_contains "$out" "efibootmgr -o"
}
test_shim_entry_moved_first() {
  _shim_setup; _efi_entries() { _efi_fixture second; }
  out=$(module_base 2>&1)
  assert_not_contains "$out" "efibootmgr --create"
  assert_contains "$out" "DRY: sudo efibootmgr -o 0003,0000,0001"
}
test_shim_requires_systemd_boot() {
  _shim_setup; BOOTLOADER=grub
  module_base > "$ROOT/out" 2>&1 && fail "expected non-zero return"
  assert_contains "$(cat "$ROOT/out")" "systemd-boot"
  assert_not_contains "$(cat "$ROOT/out")" "DRY:"
}
test_shim_off_by_default() {
  _shim_setup; SECUREBOOT=""; out=$(module_base 2>&1)
  assert_not_contains "$out" "shim"
  assert_not_contains "$out" "mokutil"
}
test_shim_unset_is_off() {
  _shim_setup; unset SECUREBOOT
  out=$(set -u; module_base 2>&1) || fail "unset SECUREBOOT must not fail under set -u: $out"
  assert_not_contains "$out" "mokutil"
}
test_shim_unknown_value_fails() {
  _shim_setup; SECUREBOOT=shmi
  module_base > "$ROOT/out" 2>&1 && fail "expected non-zero return"
  assert_contains "$(cat "$ROOT/out")" "SECUREBOOT"
  assert_not_contains "$(cat "$ROOT/out")" "DRY:"
}
# Real (non-dry) runs with run() recording calls instead of executing them.
_shim_real() {
  _shim_setup; DRY_RUN=0 SUDO=""; : > "$ROOT/calls"
  run() { echo "$*" >> "$ROOT/calls"; }
  pkg_install() { :; }; aur_install() { :; }
  mkdir -p "$ROOT/usr/share/shim-signed" "$ROOT$SHIM_DIR_REL" "$ROOT/var/lib/sbctl/keys/db" "$ROOT/etc/pacman.d/hooks"
  echo shim > "$ROOT/usr/share/shim-signed/shimx64.efi"; echo mm > "$ROOT/usr/share/shim-signed/mmx64.efi"
  _shim_file() { echo "$ROOT/usr/share/shim-signed/$1"; }
  _efi_entries() { _efi_fixture first; }
}
test_shim_real_enrolled_skips_import() {
  _shim_real; _mok_state() { echo "/tmp/x.der is already enrolled"; }
  _base_shim > "$ROOT/out" 2>&1 || fail "shim step failed: $(cat "$ROOT/out")"
  assert_not_contains "$(cat "$ROOT/calls")" "mokutil --import"
  assert_contains "$(cat "$ROOT/calls")" "openssl x509 -in $ROOT/var/lib/sbctl/keys/db/db.pem -outform DER -out"
}
test_shim_real_pending_skips_import() {
  _shim_real; _mok_state() { echo "/tmp/x.der is already in the enrollment request"; }
  _base_shim > "$ROOT/out" 2>&1 || fail "shim step failed: $(cat "$ROOT/out")"
  assert_not_contains "$(cat "$ROOT/calls")" "mokutil --import"
}
test_shim_real_mokutil_error_still_imports() {
  _shim_real; _mok_state() { echo "Failed to read MokListRT"; }
  _base_shim > "$ROOT/out" 2>&1 || fail "shim step failed: $(cat "$ROOT/out")"
  assert_contains "$(cat "$ROOT/calls")" "mokutil --import"
}
test_shim_real_up_to_date_files_not_copied() {
  _shim_real
  cp "$ROOT/usr/share/shim-signed/shimx64.efi" "$ROOT/usr/share/shim-signed/mmx64.efi" "$ROOT$SHIM_DIR_REL/"
  _base_shim > "$ROOT/out" 2>&1 || fail "shim step failed: $(cat "$ROOT/out")"
  calls=$(cat "$ROOT/calls")
  assert_not_contains "$calls" "install -Dm644"
  # Always re-signed from /usr, so a stale copy on the ESP never survives a rerun.
  assert_contains "$calls" "sbctl sign -s -o $ROOT$SHIM_DIR_REL/grubx64.efi"
}
test_shim_real_stale_file_copied() {
  _shim_real; echo old > "$ROOT$SHIM_DIR_REL/shimx64.efi"
  _base_shim > "$ROOT/out" 2>&1 || fail "shim step failed: $(cat "$ROOT/out")"
  assert_contains "$(cat "$ROOT/calls")" "install -Dm644 $ROOT/usr/share/shim-signed/shimx64.efi $ROOT$SHIM_DIR_REL/shimx64.efi"
}
test_shim_real_hooks_dir_created() {
  _shim_real; rmdir "$ROOT/etc/pacman.d/hooks"
  run() { echo "$*" >> "$ROOT/calls"; [[ $1 == mkdir ]] && command "$@"; return 0; }
  _base_shim > "$ROOT/out" 2>&1 || fail "shim step failed: $(cat "$ROOT/out")"
  assert_contains "$(cat "$ROOT/calls")" "mkdir -p $ROOT/etc/pacman.d/hooks"
}
test_shim_real_new_entry_verified_first() {
  _shim_real
  _efi_entries() { if [[ -e "$ROOT/created" ]]; then _efi_fixture created; else _efi_fixture none; fi; }
  run() { echo "$*" >> "$ROOT/calls"; [[ "$*" == *"--create"* ]] && : > "$ROOT/created"; return 0; }
  _base_shim > "$ROOT/out" 2>&1 || fail "shim step failed: $(cat "$ROOT/out")"
  calls=$(cat "$ROOT/calls")
  assert_contains "$calls" "efibootmgr --create --disk /dev/nvme0n1 --part 1"
  assert_contains "$calls" "efibootmgr -o 0004,0000"
}
test_shim_real_created_entry_missing_fails() {
  _shim_real; _efi_entries() { _efi_fixture none; }
  _base_shim > /dev/null 2>&1 && fail "entry not visible after --create must fail"
  assert_contains "$(cat "$ROOT/calls")" "efibootmgr --create"
}
test_shim_real_no_disk_fails() {
  _shim_real; _efi_entries() { _efi_fixture none; }; _esp_disk_part() { return 1; }
  _base_shim > /dev/null 2>&1 && fail "expected non-zero return"
  assert_not_contains "$(cat "$ROOT/calls")" "efibootmgr --create"
}
test_shim_real_order_failure_stops() {
  _shim_real; _efi_entries() { _efi_fixture second; }
  run() { echo "$*" >> "$ROOT/calls"; [[ "$*" != *"efibootmgr -o"* ]]; }
  _base_shim > /dev/null 2>&1 && fail "expected non-zero return"
  assert_not_contains "$(cat "$ROOT/calls")" "efibootmgr --create"
}
test_shim_real_no_sbat_fails() {
  _shim_real; _efi_has_sbat() { return 1; }
  _base_shim > "$ROOT/out" 2>&1 && fail "expected non-zero return"
  assert_contains "$(cat "$ROOT/out")" "SBAT"
  assert_eq "" "$(cat "$ROOT/calls")"
}
test_shim_real_missing_shim_file_fails() {
  _shim_real; _shim_file() { :; }
  _base_shim > /dev/null 2>&1 && fail "expected non-zero return"
  assert_eq "" "$(cat "$ROOT/calls")"
}
test_shim_real_no_esp_fails() {
  _shim_real; _esp_path() { :; }
  _base_shim > /dev/null 2>&1 && fail "expected non-zero return"
  assert_eq "" "$(cat "$ROOT/calls")"
}
test_shim_real_hook_content() {
  _shim_real
  _base_shim > "$ROOT/out" 2>&1 || fail "shim step failed: $(cat "$ROOT/out")"
  h=$(cat "$ROOT/etc/pacman.d/hooks/zz-arch-shim.hook") || fail "hook not written"
  assert_contains "$h" "Type = Package"
  assert_contains "$h" "Target = shim-signed-bin"
  assert_contains "$h" "When = PostTransaction"
  assert_contains "$h" "Exec = /usr/bin/sh -c 'install -m644 $ROOT/usr/share/shim-signed/shimx64.efi /boot/EFI/arch-shim/shimx64.efi && install -m644 $ROOT/usr/share/shim-signed/mmx64.efi /boot/EFI/arch-shim/mmx64.efi'"
}
test_shim_real_step_failure_stops() {
  _shim_real; run() { echo "$*" >> "$ROOT/calls"; [[ "$*" != *"sbctl sign"* ]]; }
  _base_shim > /dev/null 2>&1 && fail "expected non-zero return"
  calls=$(cat "$ROOT/calls")
  assert_not_contains "$calls" "mokutil"
  assert_not_contains "$calls" "efibootmgr"
}
test_shim_real_import_failure_stops() {
  _shim_real; run() { echo "$*" >> "$ROOT/calls"; [[ "$*" != *"mokutil --import"* ]]; }
  _mok_state() { echo "x is not enrolled"; }
  _base_shim > /dev/null 2>&1 && fail "expected non-zero return"
  assert_not_contains "$(cat "$ROOT/calls")" "efibootmgr"
}
