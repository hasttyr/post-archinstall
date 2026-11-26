# GPU driver module. Sourced by install.sh; entry point is module_gpu.

# State queries (test seams).
_pkg_exists() { pacman -Si "$1" > /dev/null 2>&1; }
_nvidia_modeset() { cat "$ROOT/sys/module/nvidia_drm/parameters/modeset" 2> /dev/null; }
_loader_entries() {
  local -a s=(); [[ -n "$SUDO" ]] && s=($SUDO -n)
  "${s[@]}" find "$ROOT/boot/loader/entries" -maxdepth 1 -name '*.conf' 2> /dev/null
}

# _has_token <line> <token>: whole-word match.
_has_token() { [[ " $1 " == *" $2 "* ]]; }

# _token_awk <kind> <param>: stdin -> stdout, token added where the kind says (test seam).
_token_awk() {
  awk -v kind="$1" -v p="$2" '
    function has(s,   n, a, i) { n = split(s, a, /[ \t"]+/); for (i = 1; i <= n; i++) if (a[i] == p) return 1; return 0 }
    kind == "cmdline" { sub(/[ \t]+$/, ""); if (!has($0)) $0 = $0 " " p; print; next }
    kind == "entry" && /^options[ \t]/ { if (!has($0)) $0 = $0 " " p; print; next }
    kind == "grub" && /^GRUB_CMDLINE_LINUX_DEFAULT=/ {
      if (!has($0)) { q = substr($0, length($0), 1); $0 = substr($0, 1, length($0) - 1) " " p q }
      print; next }
    { print }'
}

# _append_token <kind> <file> <param>: add the token to the file when absent.
# Returns 0 changed, 1 token already present, 2 nothing to edit (absent/empty file),
# 3 error (unreadable file, awk failure or empty output, failed write). Never writes empty content.
#   kind cmdline: whole file is one line, token appended.
#   kind entry:   `options` lines, token appended.
#   kind grub:    GRUB_CMDLINE_LINUX_DEFAULT="...", token inserted before the closing quote.
_append_token() {
  local kind=$1 file=$2 param=$3 cur new
  cur=$(_current "$file" sudo) || return 3
  [[ -n "$cur" ]] || return 2
  new=$(_token_awk "$kind" "$param" <<< "$cur") || return 3
  [[ -n "$new" ]] || return 3
  [[ "$new" == "$cur" ]] && return 1
  _store "$file" "$new" sudo || return 3
}

add_kernel_param() {
  local param=$1 f rc seen=0
  case "$BOOTLOADER" in
    systemd-boot)
      if _priv sudo test -e "$ROOT/etc/kernel/cmdline"; then
        _append_token cmdline "$ROOT/etc/kernel/cmdline" "$param"; rc=$?
        _kp_result "$rc" "$ROOT/etc/kernel/cmdline" && seen=1
        [[ $rc == 0 ]] && run $SUDO mkinitcpio -P
      else
        while IFS= read -r f; do
          [[ -n "$f" ]] || continue
          _append_token entry "$f" "$param"; rc=$?
          _kp_result "$rc" "$f" && seen=1
        done < <(_loader_entries)
      fi ;;
    grub)
      _append_token grub "$ROOT/etc/default/grub" "$param"; rc=$?
      _kp_result "$rc" "$ROOT/etc/default/grub" && seen=1
      [[ $rc == 0 ]] && run $SUDO grub-mkconfig -o /boot/grub/grub.cfg ;;
  esac
  if ((!seen)); then
    warn "No se pudo añadir $param a la configuración de arranque"
    note "Añade el parámetro de arranque $param a mano en tu gestor de arranque"
  fi
  return 0
}

# _kp_result <rc> <file>: warn on rc 3; succeed when the file was edited or already had the token.
_kp_result() {
  [[ $1 == 3 ]] && warn "No se pudo editar $2; no se modificó"
  [[ $1 == 0 || $1 == 1 ]]
}

# _gpu_install <pkgs...>: install only names that exist in the repos; warn on the rest.
_gpu_install() {
  local p ok=()
  for p in "$@"; do
    if _pkg_exists "$p"; then ok+=("$p"); else warn "El paquete $p no existe en los repos; se omite"; fi
  done
  ((${#ok[@]})) || return 0
  pkg_install "${ok[@]}"
}

module_gpu() {
  local -a pkgs=() amd=(mesa lib32-mesa vulkan-radeon lib32-vulkan-radeon)
  local -a intel=(mesa lib32-mesa vulkan-intel lib32-vulkan-intel intel-media-driver)
  local nv=0
  case "$GPU" in
    amd) pkgs=("${amd[@]}") ;;
    intel) pkgs=("${intel[@]}") ;;
    nvidia) nv=1 ;;
    hybrid-amd-nvidia) nv=1; pkgs=("${amd[@]}" nvidia-prime switcheroo-control) ;;
    hybrid-intel-nvidia) nv=1; pkgs=("${intel[@]}" nvidia-prime switcheroo-control) ;;
    *) warn "GPU desconocida; no se instala ningún driver"; return 0 ;;
  esac
  log "Configurando drivers GPU..."
  if ((nv)); then
    # Prebuilt nvidia-open covers only the plain linux kernel; linux-lts (from base) needs dkms.
    if [[ "$KERNELS" == linux ]] && ! _lts_expected; then
      pkgs+=(nvidia-open)
    else
      # shellcheck disable=SC2207
      pkgs+=(nvidia-open-dkms $(kernel_headers))
    fi
    pkgs+=(nvidia-utils lib32-nvidia-utils nvidia-settings)
  fi
  _gpu_install "${pkgs[@]}" || return 1

  if ((nv)); then
    [[ "$(_nvidia_modeset)" == Y ]] || add_kernel_param nvidia_drm.modeset=1
    enable_service nvidia-suspend.service --no-start
    enable_service nvidia-hibernate.service --no-start
    enable_service nvidia-resume.service --no-start
    write_file "$ROOT/etc/modprobe.d/nvidia.conf" \
      "options nvidia NVreg_PreserveVideoMemoryAllocations=1 NVreg_DynamicPowerManagement=0x02" sudo
    note "Reinicia para cargar el driver NVIDIA"
  fi
  [[ "$GPU" == hybrid-* ]] && enable_service switcheroo-control.service
  return 0
}
