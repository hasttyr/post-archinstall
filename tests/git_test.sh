# shellcheck disable=SC1091
source modules/git.sh

_git_setup() {
  DRY_RUN=1; NOTES=(); ROOT=$(mktemp -d)
  pkg_install() { :; }
  _git_get() { return 1; }
  _gh_logged_in() { return 1; }
}
_git_run() { module_git > "$ROOT/out" 2>&1; out=$(cat "$ROOT/out"); }

test_git_defaults() {
  _git_setup; _git_run
  assert_contains "$out" "DRY: git config --global init.defaultBranch main"
  assert_contains "$out" "DRY: git config --global core.editor code --wait"
  assert_contains "$out" "dry-run: se pediría user.email"
  assert_contains "${NOTES[*]}" "gh auth login"
}

test_git_keeps_existing() {
  _git_setup; _git_get() { echo x; }; _gh_logged_in() { return 0; }; _git_run
  assert_not_contains "$out" "git config"
  assert_not_contains "$out" "se pediría"
  assert_not_contains "${NOTES[*]}" "gh auth"
}

test_git_identity_prompted() {
  _git_setup; DRY_RUN=0; : > "$ROOT/calls"
  git() { echo "git $*" >> "$ROOT/calls"; }
  _git_ask() { [[ "$1" == Nombre* ]] && echo "Ana"; }
  module_git > /dev/null 2>&1
  assert_contains "$(cat "$ROOT/calls")" "git config --global user.name Ana"
  assert_not_contains "$(cat "$ROOT/calls")" "user.email"
  assert_contains "${NOTES[*]}" "git config --global user.email"
}

test_git_identity_trimmed_and_validated() {
  _git_setup; DRY_RUN=0; : > "$ROOT/calls"
  git() { echo "git $*" >> "$ROOT/calls"; }
  _git_ask() { [[ "$1" == Nombre* ]] && echo "  Ana Pérez  " || echo "no-es-email"; }
  module_git > /dev/null 2>&1
  assert_contains "$(cat "$ROOT/calls")" "user.name Ana Pérez"
  assert_not_contains "$(cat "$ROOT/calls")" "user.name  "
  assert_not_contains "$(cat "$ROOT/calls")" "user.email"
  assert_contains "${NOTES[*]}" "user.email"
}
