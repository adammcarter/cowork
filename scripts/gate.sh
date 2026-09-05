#!/usr/bin/env bash
# gate: the one command that means green. `/merge` runs this and nothing else.
#
# Every check runs, whatever the earlier ones did, so one run reports the whole
# picture rather than the first thing wrong. The exit status is non-zero if any
# check failed. Output is one line per check, then a summary.
#
#   COWORK_STRESS=1 scripts/gate.sh     include the stress suite (slow, opt-in)
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

log="${TMPDIR:-/tmp}/cowork-gate-$$"
mkdir -p "$log"
failed=()

check() {
  # check <name> <command...>: run, keep the output, print one line.
  local name="$1"; shift
  local out="$log/${name// /-}.log"
  local started=$SECONDS
  if "$@" >"$out" 2>&1; then
    printf '  ok       %-22s %3ss\n' "$name" "$((SECONDS - started))"
  else
    printf '  FAIL     %-22s %3ss   %s\n' "$name" "$((SECONDS - started))" "$out"
    failed+=("$name")
  fi
}

skip() {
  printf '  skipped  %-22s      %s\n' "$1" "$2"
}

echo "gate: $root"

check "build" swift build --build-tests

check "format" swiftformat --lint .
check "lint" swiftlint lint --strict --quiet

# The suites. Stress is opt-in: it exists to be run on purpose, not to make
# every landing wait on a soak.
if [[ "${COWORK_STRESS:-0}" == "1" ]]; then
  check "tests (with stress)" swift test
else
  check "tests" swift test --skip CoworkStress
fi

# The matrix, once there is one. A repo with rows must validate them and scan
# their bindings; a repo with none has nothing to check yet, and says so.
if command -v uc >/dev/null 2>&1 && compgen -G "use-cases/*/*.yml" >/dev/null; then
  check "use-cases validate" uc matrix validate --json
  check "use-cases scan" uc scan --json
else
  skip "use-cases" "no rows yet"
fi

echo
if [[ ${#failed[@]} -eq 0 ]]; then
  echo "gate: green"
  rm -rf "$log"
  exit 0
else
  echo "gate: RED — ${failed[*]}"
  echo "      logs under $log"
  exit 1
fi
