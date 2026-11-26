#!/usr/bin/env bash
# Hardware/system detection for arch-postinstall. Meant to be sourced.
# Each detect_* prints one value to stdout. System paths are prefixed with $ROOT.

ROOT="${ROOT:-}"
LSPCI_CMD="${LSPCI_CMD:-lspci -nn}"
FINDMNT_CMD="${FINDMNT_CMD:-findmnt -no FSTYPE /}"
BOOTCTL_CMD="${BOOTCTL_CMD:-sudo bootctl is-installed}"
PACMAN_INSTALLED_CMD="${PACMAN_INSTALLED_CMD:-pacman -Qq}"

detect_cpu() {
  case $(awk -F': *' '/^vendor_id/ {print $2; exit}' "$ROOT/proc/cpuinfo" 2> /dev/null) in
    AuthenticAMD) echo amd ;;
    GenuineIntel) echo intel ;;
    *) echo unknown ;;
  esac
}

detect_gpu() {
  local line vendor amd=0 intel=0 nvidia=0
  while IFS= read -r line; do
    [[ $line =~ \[(0300|0302|0380)\] ]] || continue
    [[ $line =~ \[([0-9a-f]{4}):[0-9a-f]{4}\][^[]*$ ]] || continue
    vendor=${BASH_REMATCH[1]}
    case $vendor in
      1002) amd=1 ;;
      8086) intel=1 ;;
      10de) nvidia=1 ;;
    esac
  done < <(eval "$LSPCI_CMD")
  if ((nvidia && amd)); then echo hybrid-amd-nvidia
  elif ((nvidia && intel)); then echo hybrid-intel-nvidia
  elif ((nvidia)); then echo nvidia
  elif ((amd)); then echo amd
  elif ((intel)); then echo intel
  else echo unknown
  fi
}

detect_laptop() {
  local chassis
  chassis=$(cat "$ROOT/sys/class/dmi/id/chassis_type" 2> /dev/null)
  case $chassis in
    8 | 9 | 10 | 14 | 31 | 32) echo 1; return ;;
  esac
  compgen -G "$ROOT/sys/class/power_supply/BAT*" > /dev/null && echo 1 || echo 0
}

detect_fs() { eval "$FINDMNT_CMD"; }

# /boot may be root-only, so fall back to installed packages for grub/limine.
detect_bootloader() {
  if eval "$BOOTCTL_CMD" > /dev/null 2>&1; then echo systemd-boot
  elif [[ -d "$ROOT/boot/grub" ]] || is_installed grub; then echo grub
  elif [[ -d "$ROOT/boot/limine" ]] || is_installed limine; then echo limine
  else echo unknown
  fi
}

detect_encrypted() {
  grep -qE 'cryptdevice=|rd\.luks' "$ROOT/proc/cmdline" 2> /dev/null && echo 1 || echo 0
}

detect_kernels() {
  eval "$PACMAN_INSTALLED_CMD" | grep -xF -e linux -e linux-zen -e linux-lts -e linux-hardened | paste -sd' '
}

detect_bluetooth() { [[ -e "$ROOT/sys/class/bluetooth" ]] && echo 1 || echo 0; }
