#!/usr/bin/env bash
# Minimal test runner: sources tests/*_test.sh, runs every test_* function in a
# subshell (with a fresh lib/common.sh), prints PASS/FAIL. Exit code = failures.
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

fail() { printf 'assertion failed: %s\n' "$*" >&2; exit 1; }
assert_eq() { [[ "$1" == "$2" ]] || fail "expected [$1], got [$2]"; }
assert_contains() { [[ "$1" == *"$2"* ]] || fail "[$1] does not contain [$2]"; }
assert_not_contains() { [[ "$1" != *"$2"* ]] || fail "[$1] contains [$2]"; }

for f in tests/*_test.sh; do
  # shellcheck disable=SC1090
  source "$f"
done

failures=0
for t in $(declare -F | awk '$3 ~ /^test_/ {print $3}'); do
  if out=$( (source lib/common.sh && "$t") 2>&1 ); then
    echo "PASS $t"
  else
    echo "FAIL $t"
    [[ -n "$out" ]] && printf '  %s\n' "${out//$'\n'/$'\n  '}"
    failures=$((failures + 1))
  fi
done
exit "$failures"
