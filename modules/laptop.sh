# Laptop module: power profiles and sanity checks. Entry point is module_laptop.
# @order 40
# @menu Portátil

_tlp_installed() { is_installed tlp; }

module_laptop() {
  log "Configurando portátil..."
  pkg_install power-profiles-daemon
  enable_service power-profiles-daemon.service
  _tlp_installed && warn "tlp está instalado y entra en conflicto con power-profiles-daemon; desinstálalo"
  grep -q s2idle "$ROOT/sys/power/mem_sleep" 2> /dev/null \
    || warn "/sys/power/mem_sleep no ofrece s2idle; la suspensión puede no funcionar bien"
  compgen -G "$ROOT/sys/class/net/*/wireless" > /dev/null \
    || warn "No se encontró ninguna interfaz inalámbrica"
  return 0
}
