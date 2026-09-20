#!/usr/bin/env bash
# Run the ONE suite that codifies a row, and refuse to pass on nothing.
#
# `swift test --filter` matches test ids — Module.Type/function — never a
# suite's display name, so a filter built from a row id matches nothing and
# exits 0 having proved nothing. This finds the test file carrying the row's
# marker, reads the suite type's name out of it, filters on that, and fails
# when the run matched no tests. A verifier that cannot fail is not a verifier.
set -uo pipefail

slug="${1:-}"
[[ -n "$slug" ]] || { echo "run.sh: no slug given" >&2; exit 2; }

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
cd "$repo"

# The one file that carries the marker for this row.
mapfile -t carrying < <(rg -l --fixed-strings "//: @use-case:$slug" Tests | rg -v '/verifiers/' || true)
if [[ ${#carrying[@]} -eq 0 ]]; then
  echo "run.sh: no test file carries the marker for $slug — a gap in us, not a defect" >&2
  exit 3
fi
if [[ ${#carrying[@]} -gt 1 ]]; then
  echo "run.sh: ${#carrying[@]} files carry the marker for $slug: ${carrying[*]}" >&2
  exit 3
fi

# The suite TYPE the filter needs, not its display name.
type="$(rg -o -m1 '^struct (\w+)' -r '$1' "${carrying[0]}")"
[[ -n "$type" ]] || { echo "run.sh: no suite type in ${carrying[0]}" >&2; exit 3; }

log="$(mktemp)"
swift test --filter "$type" >"$log" 2>&1
status=$?
tail -3 "$log"
if rg -q 'No matching test cases were run' "$log"; then
  echo "run.sh: the filter for $slug matched no tests — nothing was proved" >&2
  rm -f "$log"
  exit 3
fi
if ! rg -q 'Test run with' "$log"; then
  echo "run.sh: no test run was reported for $slug — nothing was proved" >&2
  rm -f "$log"
  exit 3
fi
# A suite whose every case was skipped reports a passing run, because nothing
# in it failed. Nothing in it ran either, and a row is not proven by a verifier
# that declined to check it: an opt-in suite left off would otherwise count
# toward the matrix exactly as a suite that really ran.
if rg -q '􀙟|skipped:' "$log" && ! rg -q '􁁛  Test "' "$log"; then
  echo "run.sh: every case for $slug was skipped — nothing was proved" >&2
  rg -o 'skipped: .*' "$log" | head -1 >&2
  rm -f "$log"
  exit 3
fi
rm -f "$log"
exit "$status"
