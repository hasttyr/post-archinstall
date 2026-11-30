#!/usr/bin/env bash
# Checks that every package the modules would install exists: repo names against the
# pacman sync databases, AUR names against the AUR RPC. Needs synced pacman databases
# (with multilib) and network. Usage: tests/pkgs_check.sh
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
set -uo pipefail

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# _collect <VAR=value...>: run every module in dry-run with that config, record package names.
_collect() (
  # shellcheck disable=SC1091
  source lib/common.sh
  # shellcheck disable=SC1091
  source lib/detect.sh
  DRY_RUN=1 SUDO="" PACMAN_INSTALLED_CMD="printf ''" HOME="$work/home" ROOT="$work/root"
  CPU=amd GPU=amd LAPTOP=1 FS=btrfs BOOTLOADER=systemd-boot ENCRYPTED=1 KERNELS=linux
  BLUETOOTH=1 PRINTING=1 GAMING_LAUNCHERS="lutris heroic" SCX=1 BRAVE=1 ACCENT=blue SECUREBOOT=""
  MODULES="base" CLAUDE_SETUP_DIR=/nonexistent
  local kv f
  for kv in "$@"; do declare "$kv"; done
  for f in modules/*.sh; do
    # shellcheck disable=SC1090
    source "$f"
  done
  pkg_install() { printf '%s\n' "$@" >> "$work/repo"; }
  aur_install() { printf '%s\n' "$@" >> "$work/aur"; }
  # Never filter by existence here: that is what this script checks.
  _pkg_exists() { return 0; }
  _has_yay() { return 1; }
  _extension_installed() { return 1; }
  for f in modules/*.sh; do
    f=${f##*/}
    "module_${f%.sh}" > /dev/null 2>&1 < /dev/null || true
  done
)

mkdir -p "$work/home" "$work/root"
: > "$work/repo"; : > "$work/aur"
_collect
_collect GPU=intel CPU=intel BOOTLOADER=grub KERNELS=linux-zen
_collect GPU=nvidia BOOTLOADER=limine KERNELS="linux linux-lts"
_collect GPU=nvidia MODULES=gpu
_collect GPU=hybrid-amd-nvidia SECUREBOOT=shim
_collect GPU=hybrid-intel-nvidia

fail=0
sort -u "$work/repo" -o "$work/repo"
sort -u "$work/aur" -o "$work/aur"
pacman -Slq | sort -u > "$work/sync"
# Names not in any repo may still be a provide (e.g. java-runtime): ask pacman to resolve them.
while IFS= read -r p; do
  pacman -Sp --print-format %n "$p" > /dev/null 2>&1 && continue
  echo "FALTA en los repos: $p"
  fail=1
done < <(comm -23 "$work/repo" "$work/sync")

if [[ -s "$work/aur" ]]; then
  # shellcheck disable=SC2046
  found=$(curl -fsS "https://aur.archlinux.org/rpc/v5/info?$(printf 'arg[]=%s&' $(cat "$work/aur"))" |
    jq -r '.results[].Name' | sort -u) || { echo "No se pudo consultar AUR"; exit 1; }
  while IFS= read -r p; do
    echo "FALTA en AUR: $p"
    fail=1
  done < <(comm -23 "$work/aur" <(printf '%s\n' "$found"))
fi

echo "Revisados: $(wc -l < "$work/repo") de repos, $(wc -l < "$work/aur") de AUR"
exit "$fail"
