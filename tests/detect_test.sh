# shellcheck disable=SC1091
source lib/detect.sh

test_gpu_hybrid_amd_nvidia() {
  LSPCI_CMD="cat tests/fixtures/lspci_laptop.txt"
  assert_eq "hybrid-amd-nvidia" "$(detect_gpu)"
}
test_gpu_hybrid_intel_nvidia() {
  LSPCI_CMD="printf '00:02.0 VGA compatible controller [0300]: Intel [8086:a7a0]\n01:00.0 3D controller [0302]: NVIDIA [10de:28a0]\n'"
  assert_eq "hybrid-intel-nvidia" "$(detect_gpu)"
}
test_gpu_ignores_nvidia_audio() {
  LSPCI_CMD="printf '01:00.0 VGA compatible controller [0300]: AMD [1002:73bf]\n01:00.1 Audio device [0403]: NVIDIA [10de:22eb]\n'"
  assert_eq "amd" "$(detect_gpu)"
}
test_gpu_nvidia_only() {
  LSPCI_CMD="printf '01:00.0 VGA compatible controller [0300]: NVIDIA [10de:2d59]\n'"
  assert_eq "nvidia" "$(detect_gpu)"
}
test_laptop_chassis() { ROOT=tests/fixtures/laptop; assert_eq "1" "$(detect_laptop)"; }
test_desktop_chassis() { ROOT=tests/fixtures/desktop; assert_eq "0" "$(detect_laptop)"; }
test_laptop_by_battery() {
  ROOT=$(mktemp -d); mkdir -p "$ROOT/sys/class/power_supply/BAT1"
  assert_eq "1" "$(detect_laptop)"
}
test_cpu_amd() { ROOT=tests/fixtures/laptop; assert_eq "amd" "$(detect_cpu)"; }
test_cpu_intel() { ROOT=tests/fixtures/desktop; assert_eq "intel" "$(detect_cpu)"; }
test_cpu_unknown() { ROOT=$(mktemp -d); assert_eq "unknown" "$(detect_cpu)"; }
test_encrypted() { ROOT=tests/fixtures/laptop; assert_eq "1" "$(detect_encrypted)"; }
test_not_encrypted() { ROOT=tests/fixtures/desktop; assert_eq "0" "$(detect_encrypted)"; }
test_bluetooth() {
  ROOT=tests/fixtures/laptop; assert_eq "1" "$(detect_bluetooth)"
  ROOT=tests/fixtures/desktop; assert_eq "0" "$(detect_bluetooth)"
}
test_fs() { FINDMNT_CMD="echo btrfs"; assert_eq "btrfs" "$(detect_fs)"; }
test_kernels() {
  PACMAN_INSTALLED_CMD="printf 'linux-zen\nlinux-zen-headers\nbash\nlinux-lts\n'"
  assert_eq "linux-zen linux-lts" "$(detect_kernels)"
}
test_bootloader_systemd_boot() {
  BOOTCTL_CMD=true; ROOT=tests/fixtures/desktop
  assert_eq "systemd-boot" "$(detect_bootloader)"
}
test_bootloader_grub() {
  BOOTCTL_CMD=false; ROOT=tests/fixtures/grub; PACMAN_INSTALLED_CMD="printf 'grub\n'"
  assert_eq "grub" "$(detect_bootloader)"
}
test_bootloader_unknown() {
  BOOTCTL_CMD=false; ROOT=tests/fixtures/desktop; PACMAN_INSTALLED_CMD="printf 'bash\n'"
  assert_eq "unknown" "$(detect_bootloader)"
}
