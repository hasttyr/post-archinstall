# shellcheck disable=SC1091
source lib/detect.sh
source modules/gpu.sh
source modules/laptop.sh

_gpu_setup() {
  DRY_RUN=1; PACMAN_INSTALLED_CMD="printf ''"; SUDO=sudo
  ROOT=$(mktemp -d); mkdir -p "$ROOT/sys/module/nvidia_drm/parameters"
  CPU=amd GPU=amd LAPTOP=1 FS=btrfs BOOTLOADER=systemd-boot ENCRYPTED=0 KERNELS="linux-zen"
  systemctl() { return 1; }
  sudo() { "$@"; }
  _pkg_exists() { return 0; }
}

test_gpu_hybrid_packages() {
  _gpu_setup; GPU=hybrid-amd-nvidia KERNELS=linux-zen
  out=$(module_gpu 2>&1)
  assert_contains "$out" "nvidia-open-dkms"
  assert_contains "$out" "linux-zen-headers"
  assert_contains "$out" "vulkan-radeon"
  assert_contains "$out" "switcheroo-control"
  assert_contains "$out" "nvidia-prime"
  assert_contains "$out" "systemctl enable --now switcheroo-control.service"
}
test_gpu_amd_and_intel() {
  _gpu_setup; out=$(module_gpu 2>&1)
  assert_contains "$out" "lib32-vulkan-radeon"
  assert_not_contains "$out" "nvidia"
  GPU=intel; out=$(module_gpu 2>&1)
  assert_contains "$out" "intel-media-driver"
  assert_contains "$out" "lib32-vulkan-intel"
}
test_gpu_nvidia_plain_linux() {
  _gpu_setup; GPU=nvidia KERNELS=linux
  out=$(module_gpu 2>&1)
  assert_contains "$out" "nvidia-open "
  assert_not_contains "$out" "nvidia-open-dkms"
  assert_contains "$out" "lib32-nvidia-utils"
}
test_gpu_nvidia_services_modprobe_note() {
  _gpu_setup; GPU=nvidia
  module_gpu > "$ROOT/out" 2>&1; out=$(cat "$ROOT/out")
  assert_contains "$out" "systemctl enable nvidia-suspend.service"
  assert_contains "$out" "systemctl enable nvidia-hibernate.service"
  assert_contains "$out" "systemctl enable nvidia-resume.service"
  assert_not_contains "$out" "enable --now nvidia-"
  assert_contains "$out" "DRY: write $ROOT/etc/modprobe.d/nvidia.conf"
  assert_contains "$(printf '%s\n' "${NOTES[@]}")" "Reinicia para cargar el driver NVIDIA"
}
test_gpu_modeset_already_y_skips_param() {
  _gpu_setup; GPU=nvidia; echo Y > "$ROOT/sys/module/nvidia_drm/parameters/modeset"
  add_kernel_param() { echo "PARAM $1"; }
  out=$(module_gpu 2>&1)
  assert_not_contains "$out" "PARAM"
  echo N > "$ROOT/sys/module/nvidia_drm/parameters/modeset"
  out=$(module_gpu 2>&1)
  assert_contains "$out" "PARAM nvidia_drm.modeset=1"
}
test_gpu_missing_package_warned() {
  _gpu_setup; _pkg_exists() { [[ $1 != vulkan-radeon ]]; }
  out=$(module_gpu 2>&1)
  assert_contains "$out" "WARN:"
  assert_contains "$out" "vulkan-radeon"
  assert_not_contains "$out" "DRY: sudo pacman -S --needed --noconfirm -- mesa lib32-mesa vulkan-radeon"
  assert_contains "$out" "lib32-vulkan-radeon"
}
test_gpu_unknown() {
  _gpu_setup; GPU=unknown
  out=$(module_gpu 2>&1); rc=$?
  assert_eq 0 "$rc"
  assert_contains "$out" "WARN:"
  assert_not_contains "$out" "DRY:"
}

test_kernel_param_no_dup() {
  _gpu_setup; mkdir -p "$ROOT/boot/loader/entries"
  echo "options root=x nvidia_drm.modeset=1" > "$ROOT/boot/loader/entries/a.conf"
  BOOTLOADER=systemd-boot DRY_RUN=0 SUDO=""
  add_kernel_param nvidia_drm.modeset=1 > /dev/null 2>&1
  assert_eq 1 "$(grep -o 'nvidia_drm.modeset=1' "$ROOT/boot/loader/entries/a.conf" | wc -l)"
}
test_kernel_param_appends() {
  _gpu_setup; mkdir -p "$ROOT/boot/loader/entries"
  printf 'title Arch\noptions root=x\n' > "$ROOT/boot/loader/entries/a.conf"
  BOOTLOADER=systemd-boot DRY_RUN=0 SUDO=""
  add_kernel_param nvidia_drm.modeset=1 > /dev/null 2>&1
  assert_contains "$(cat "$ROOT/boot/loader/entries/a.conf")" "options root=x nvidia_drm.modeset=1"
  assert_contains "$(cat "$ROOT/boot/loader/entries/a.conf")" "title Arch"
  [[ -e "$ROOT/boot/loader/entries/a.conf.bak" ]] || fail "no .bak"
}
test_kernel_param_cmdline_uki() {
  _gpu_setup; mkdir -p "$ROOT/etc/kernel"
  echo "root=UUID=1 rw quiet" > "$ROOT/etc/kernel/cmdline"
  BOOTLOADER=systemd-boot DRY_RUN=0 SUDO=""
  : > "$ROOT/calls"
  mkinitcpio() { echo "mkinitcpio $*" >> "$ROOT/calls"; }
  add_kernel_param nvidia_drm.modeset=1 > /dev/null 2>&1
  assert_eq "root=UUID=1 rw quiet nvidia_drm.modeset=1" "$(cat "$ROOT/etc/kernel/cmdline")"
  assert_eq 1 "$(wc -l < "$ROOT/etc/kernel/cmdline")"
  [[ -e "$ROOT/etc/kernel/cmdline.bak" ]] || fail "no .bak"
  assert_eq "mkinitcpio -P" "$(cat "$ROOT/calls")"
  add_kernel_param nvidia_drm.modeset=1 > /dev/null 2>&1
  assert_eq "root=UUID=1 rw quiet nvidia_drm.modeset=1" "$(cat "$ROOT/etc/kernel/cmdline")"
  assert_eq 1 "$(wc -l < "$ROOT/calls")"
}
test_kernel_param_grub() {
  _gpu_setup; mkdir -p "$ROOT/etc/default"
  printf 'GRUB_TIMEOUT=5\nGRUB_CMDLINE_LINUX_DEFAULT="quiet splash"\n' > "$ROOT/etc/default/grub"
  BOOTLOADER=grub DRY_RUN=0 SUDO=""
  : > "$ROOT/calls"
  grub-mkconfig() { echo "grub-mkconfig $*" >> "$ROOT/calls"; }
  add_kernel_param nvidia_drm.modeset=1 > /dev/null 2>&1
  assert_contains "$(cat "$ROOT/etc/default/grub")" 'GRUB_CMDLINE_LINUX_DEFAULT="quiet splash nvidia_drm.modeset=1"'
  assert_contains "$(cat "$ROOT/calls")" "grub-mkconfig -o /boot/grub/grub.cfg"
  add_kernel_param nvidia_drm.modeset=1 > /dev/null 2>&1
  assert_eq 1 "$(wc -l < "$ROOT/calls")"
}
test_kernel_param_unknown_bootloader() {
  _gpu_setup; BOOTLOADER=limine
  add_kernel_param nvidia_drm.modeset=1 > /dev/null 2>&1
  assert_contains "$(printf '%s\n' "${NOTES[@]}")" "nvidia_drm.modeset=1"
}

test_laptop_basic() {
  _gpu_setup; mkdir -p "$ROOT/sys/power" "$ROOT/sys/class/net/wlan0/wireless"
  echo "s2idle [deep]" > "$ROOT/sys/power/mem_sleep"
  out=$(module_laptop 2>&1)
  assert_contains "$out" "power-profiles-daemon"
  assert_contains "$out" "enable --now power-profiles-daemon.service"
  assert_not_contains "$out" "WARN:"
}
test_laptop_warnings() {
  _gpu_setup; mkdir -p "$ROOT/sys/power"
  echo "[deep]" > "$ROOT/sys/power/mem_sleep"
  PACMAN_INSTALLED_CMD="echo tlp"
  out=$(module_laptop 2>&1)
  assert_contains "$out" "WARN: tlp"
  assert_contains "$out" "s2idle"
  assert_contains "$out" "inalámbrica"
}

test_kernel_param_nothing_edited_warns() {
  _gpu_setup; BOOTLOADER=systemd-boot DRY_RUN=0 SUDO=""
  out=$(add_kernel_param nvidia_drm.modeset=1 2>&1)
  assert_contains "$out" "WARN:"
  add_kernel_param nvidia_drm.modeset=1 > /dev/null 2>&1
  assert_contains "$(printf '%s\n' "${NOTES[@]}")" "nvidia_drm.modeset=1"
}
test_kernel_param_present_no_warn() {
  _gpu_setup; mkdir -p "$ROOT/boot/loader/entries"
  echo "options root=x nvidia_drm.modeset=1" > "$ROOT/boot/loader/entries/a.conf"
  BOOTLOADER=systemd-boot DRY_RUN=0 SUDO=""
  out=$(add_kernel_param nvidia_drm.modeset=1 2>&1)
  assert_not_contains "$out" "WARN:"
}

test_kernel_param_unreadable_warns() {
  [[ $EUID == 0 ]] && return 0
  _gpu_setup; mkdir -p "$ROOT/etc/default"
  printf 'GRUB_CMDLINE_LINUX_DEFAULT="quiet"\n' > "$ROOT/etc/default/grub"
  chmod 000 "$ROOT/etc/default/grub"
  BOOTLOADER=grub DRY_RUN=0 SUDO=""
  : > "$ROOT/calls"
  grub-mkconfig() { echo called >> "$ROOT/calls"; }
  out=$(add_kernel_param nvidia_drm.modeset=1 2>&1)
  assert_contains "$out" "WARN: No se pudo editar $ROOT/etc/default/grub"
  assert_eq 0 "$(wc -l < "$ROOT/calls")"
  chmod 600 "$ROOT/etc/default/grub"
  assert_eq 'GRUB_CMDLINE_LINUX_DEFAULT="quiet"' "$(cat "$ROOT/etc/default/grub")"
}
test_kernel_param_unknown_bootloader_warns() {
  _gpu_setup; BOOTLOADER=limine
  out=$(add_kernel_param nvidia_drm.modeset=1 2>&1)
  assert_contains "$out" "WARN:"
}
test_kernel_param_empty_awk_no_write() {
  _gpu_setup; mkdir -p "$ROOT/etc/default"
  printf 'GRUB_CMDLINE_LINUX_DEFAULT="quiet"\n' > "$ROOT/etc/default/grub"
  BOOTLOADER=grub DRY_RUN=0 SUDO=""
  : > "$ROOT/calls"
  grub-mkconfig() { echo called >> "$ROOT/calls"; }
  _token_awk() { cat > /dev/null; }
  out=$(add_kernel_param nvidia_drm.modeset=1 2>&1)
  assert_contains "$out" "WARN:"
  assert_eq 'GRUB_CMDLINE_LINUX_DEFAULT="quiet"' "$(cat "$ROOT/etc/default/grub")"
  [[ ! -e "$ROOT/etc/default/grub.bak" ]] || fail "unexpected write"
  assert_eq 0 "$(wc -l < "$ROOT/calls")"
}
test_gpu_nvidia_linux_with_base_uses_dkms() {
  _gpu_setup; GPU=nvidia KERNELS=linux MODULES="base gpu"
  out=$(module_gpu 2>&1)
  assert_contains "$out" "nvidia-open-dkms"
  assert_contains "$out" "linux-headers"
  assert_contains "$out" "linux-lts-headers"
}
test_gpu_nvidia_linux_with_lts_installed_uses_dkms() {
  _gpu_setup; GPU=nvidia KERNELS=linux MODULES="gpu"; PACMAN_INSTALLED_CMD="echo linux-lts"
  out=$(module_gpu 2>&1)
  assert_contains "$out" "nvidia-open-dkms"
  assert_contains "$out" "linux-lts-headers"
}
test_gpu_install_failure_stops_module() {
  _gpu_setup; GPU=nvidia; DRY_RUN=0
  pkg_install() { return 1; }
  add_kernel_param() { echo "PARAM $1"; }
  out=$(module_gpu 2>&1) && fail "expected non-zero return"
  assert_not_contains "$out" "PARAM"
  assert_not_contains "$out" "nvidia-suspend"
}
test_gpu_nvidia_vaapi() {
  _gpu_setup; GPU=nvidia; out=$(module_gpu 2>&1); assert_contains "$out" "libva-nvidia-driver"
  GPU=hybrid-amd-nvidia; out=$(module_gpu 2>&1); assert_not_contains "$out" "libva-nvidia-driver"
}
