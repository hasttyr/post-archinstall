# Git module: git + GitHub CLI, recommended defaults and your identity.
# Sourced by install.sh; entry point is module_git.
# @order 85
# @menu Git y GitHub CLI

# State queries (test seams).
_git_get() { git config --global --get "$1" 2> /dev/null; }
_git_ask() { whiptail --title "Git" --inputbox "$1" 10 60 3>&1 1>&2 2>&3; }
_gh_logged_in() { gh auth status > /dev/null 2>&1; }

# Non-personal git defaults; set only when the key is unset.
_GIT_DEFAULTS=(
  init.defaultBranch=main
  pull.rebase=true
  rebase.autoStash=true
  push.autoSetupRemote=true
  fetch.prune=true
  rerere.enabled=true
  diff.colorMoved=zebra
  diff.algorithm=histogram
  merge.conflictStyle=zdiff3
  "core.editor=code --wait"
)

module_git() {
  log "Configurando git..."
  pkg_install git github-cli || return 1
  local kv key val label
  for kv in "${_GIT_DEFAULTS[@]}"; do
    key=${kv%%=*}
    [[ -n "$(_git_get "$key")" ]] || run git config --global "$key" "${kv#*=}"
  done
  # Identity is personal: ask for it, never invent it.
  for key in user.name user.email; do
    [[ -n "$(_git_get "$key")" ]] && continue
    [[ $key == user.name ]] && label="Nombre para los commits de git:" || label="Email para los commits de git:"
    if [[ "$DRY_RUN" == 1 ]]; then
      log "dry-run: se pediría $key"
      continue
    fi
    val=$(_git_ask "$label") || val=""
    val=${val#"${val%%[![:space:]]*}"}; val=${val%"${val##*[![:space:]]}"}
    [[ $key == user.email && "$val" != ?*@?*.?* ]] && val=""
    if [[ -n "$val" ]]; then
      run git config --global "$key" "$val"
    else
      note "Configura git a mano: git config --global $key \"...\""
    fi
  done
  _gh_logged_in || note "Inicia sesión en GitHub: gh auth login && gh auth setup-git"
  return 0
}
