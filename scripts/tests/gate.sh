#!/usr/bin/env bash
# gate: the one command that means green. `/merge` runs this and nothing else.
#
# Every check runs, whatever the earlier ones did, so one run reports the whole
# picture rather than the first thing wrong. The exit status is non-zero if any
# check failed. Output is one line per check, then a summary.
#
# The gate grows with the tree: a check joins when what it reads exists.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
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

# The import check makes an import the manifest does not declare a build
# error, so the arrows between the boxes are the compiler's to hold. It speaks
# only for modules it recompiles; "boundaries" reads every file regardless.
check "build" swift build --build-tests --explicit-target-dependency-import-check error

check "format" swiftformat --lint .
check "lint" swiftlint lint --strict --quiet
check "shape" scripts/tests/one-type-per-file.sh
check "neutral" scripts/tests/nothing-personal.sh
check "boundaries" scripts/tests/boundaries.sh
check "contract" scripts/tests/contract-imports.sh

if command -v use-cases >/dev/null 2>&1; then
  check "use-cases gate" use-cases status --gate
else
  skip "use-cases" "use-cases is not installed"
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
