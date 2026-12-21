#!/usr/bin/env bash
# gate: the one command that means green. `/merge` runs this and nothing else.
#
# Every check runs, whatever the earlier ones did, so one run reports the whole
# picture rather than the first thing wrong. The exit status is non-zero if any
# check failed. Output is one line per check, then a summary.
#
#   COWORK_STRESS=1 scripts/tests/gate.sh     add the soak tests, as a step of their own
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
check "words" scripts/tests/failure-words.sh
check "version" scripts/tests/version-matches-tag.sh

# With Use Cases installed, the suites' run is also its test step: `verify
# --start` names where the event stream goes, `swift test` writes it there,
# and `verify --finish` turns it into a verdict per use case. The tests check
# keeps the plain pass or fail, which also covers tests that prove no use case;
# `status --gate` then says whether any use case blocks. Without the tool the
# suites still run and the use-case checks say they were skipped.
stream="$log/tests.jsonl"
started=""
run_id=""
if command -v use-cases >/dev/null 2>&1; then
  started="$(use-cases verify --start --json 2>&1)"
  run_id="$(sed -n 's/.*"run_id" *: *"\([^"]*\)".*/\1/p' <<<"$started")"
  report="$(sed -n 's/.*"swift-tests" *: *"\([^"]*\)".*/\1/p' <<<"$started")"
  [[ -n "$run_id" && -n "$report" ]] && stream="$report"
fi

# The suites, run once, with the soak off. Soak cases carry the `.soak` trait
# and run only under COWORK_STRESS=1, so every landing stays fast and the soak
# still exists. When asked for, the soak runs after, alone: beside the
# ordinary suites on a three-core runner it starved their time-limited tests.
# It folds its results into the same stream, so Use Cases reads one report.
check "tests" env COWORK_STRESS=0 swift test \
  --experimental-event-stream-output "$stream" \
  --experimental-event-stream-version 0
if [[ "${COWORK_STRESS:-0}" == "1" ]]; then
  check "soak" python3 -I scripts/tests/soak.py "$stream"
fi

if command -v use-cases >/dev/null 2>&1; then
  if [[ -n "$run_id" && -n "$report" ]]; then
    check "use-cases verify" use-cases verify --finish --run-id "$run_id"
  else
    check "use-cases verify" sh -c 'printf "%s\n" "$1"; exit 1' _ "$started"
  fi
  # The real-binary journeys record their own routes' verdicts, so they run
  # before the gate reads them.
  check "journeys" scripts/tests/journeys.sh
  check "use-cases gate" use-cases status --gate
else
  check "journeys" scripts/tests/journeys.sh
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
