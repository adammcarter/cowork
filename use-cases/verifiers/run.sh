#!/usr/bin/env bash
# Does the BUILT EXECUTABLE do what this row says?
#
# This is glue and nothing else. `uc` invokes a command per row, so a command
# has to exist; everything it calls through to already lives in the repo. The
# journeys are Swift tests in `CoworkTests`, which drives the real `cowork`
# binary over the same stdio a real client uses. No second MCP client, no
# second language, nothing to keep in step.
#
# It replaces a stub that failed everything. That stub was right while no
# behaviour existed and became a lie the moment behaviour did — every row read
# "not proven" long after it worked, and nobody could tell that apart from a row
# that was genuinely broken.
#
# A FEW ROWS ARE ANSWERED BY A UNIT SUITE instead, and the table names which.
# Station 8 found four rows whose behaviour had real passing tests that this
# table simply had no line for, so the gate read them as failures for a reason
# about US. A unit suite is WEAKER evidence than a journey — it proves the rule
# rather than the running product — so a line pointing at one is a deliberate,
# visible second best rather than a convention. Upgrade it when the row earns a
# journey.
#
# TWO WAYS TO FAIL, and telling them apart is the point:
#   the journey ran and the behaviour did not hold   ← a defect in cowork
#   no journey is written for this row yet           ← a gap in US
# `uc` sees only pass or fail, so that lives in the message. Read it before
# concluding anything about the product.
set -euo pipefail

slug="${1:-}"
[[ -n "$slug" ]] || { echo "run.sh: no slug given" >&2; exit 2; }

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo="$(cd "$here/../.." && pwd)"

# slug -> the test suite that answers it. Explicit and greppable: a convention
# mapping names to names would silently pass a row whose journey was renamed.
filter=""
while IFS=$'\t' read -r row suite; do
    [[ "$row" == "$slug" ]] && filter="$suite"
done < "$here/journeys.tsv"

if [[ -z "$filter" ]]; then
    echo "NO JOURNEY WRITTEN for '${slug}'." >&2
    echo "A gap in the acceptance harness, NOT evidence the behaviour is" >&2
    echo "broken or missing. Add a suite to Tests/CoworkTests and a line to" >&2
    echo "$here/journeys.tsv to close it." >&2
    exit 1
fi

cd "$repo"
exec swift test --filter "$filter"
