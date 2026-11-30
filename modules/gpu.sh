# GPU driver module. Sourced by install.sh; entry point is module_gpu.
# @order 30
# @menu Drivers GPU
# @deps base

# State queries (test seams).
_pkg_exists() { pacman -Si "$1" > /dev/null 2>&1; }
_nvidia_modeset() { cat "$ROOT/sys/module/nvidia_drm/parameters/modeset" 2> /dev/null; }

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
    nvidia) nv=1; pkgs=(libva-nvidia-driver) ;;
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
