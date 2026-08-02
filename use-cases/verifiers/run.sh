#!/usr/bin/env bash
# Every row in this workspace is PLANNED: the dispatcher does not exist yet, so
# no row can be verified. This verifier exists so that a row can never pass by
# existing — it exits non-zero for every slug until a real journey replaces it.
set -euo pipefail
slug="${1:-<no-slug>}"
echo "no journey exists for '${slug}': the dispatcher is unimplemented (all rows are PLANNED)" >&2
exit 1
