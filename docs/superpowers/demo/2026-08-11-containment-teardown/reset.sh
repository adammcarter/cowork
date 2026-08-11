#!/bin/bash
# Returns the machine to the state the demo started from.
#
# Paths are derived, never baked in: STAGE is COWORK_DEMO_STAGE if set, else
# `cowork-demo-stage` under this user's temp root -- the same rule stage.py and
# bin/uc-drive.py use, so an override applied to one is seen by all three.
set -u

PACK="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN="$PACK/bin"
TMPROOT="${TMPDIR:-/tmp}"
TMPROOT="${TMPROOT%/}"
STAGE="${COWORK_DEMO_STAGE:-$TMPROOT/cowork-demo-stage}"
# Canonicalised the same way stage.py canonicalises it, so all three tools name
# the stage identically -- one directory, one spelling on screen.
[ -d "$STAGE" ] && STAGE="$(cd "$STAGE" && pwd -P)"
FIX="$STAGE/fixtures"

# Agreed with stage.py, and fixed for the same reason it is fixed there.
ESCAPEE_MARKER="cowork-demo-escapee"

shopt -s nullglob

if [ ! -d "$FIX" ]; then
  echo "nothing staged at $STAGE -- nothing to reset"
else
  pids=("$FIX"/*/worker.pid)
  if [ ${#pids[@]} -gt 0 ]; then
    "$BIN/clean-up-orphan.sh" "${pids[@]}"
  else
    echo "no worker pid files -- nothing was left running"
  fi
  rm -rf "$FIX"/*/records
  echo "records roots cleared under $FIX"
fi

pkill -f "$ESCAPEE_MARKER" 2>/dev/null && echo "an escapee was still running and was removed"

"$BIN/canary.sh"
