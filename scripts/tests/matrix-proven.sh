#!/usr/bin/env bash
# Every row proven, or the gate is red. `uc scan` exits 0 whatever it finds —
# its verdict is in the JSON — and on 2026-09-07 three drifted rows went
# through a green gate that way. This reads the verdict.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
uc scan --json 2>/dev/null | python3 -c '
import json, sys
d = json.load(sys.stdin)["data"]["status"]
claim = d["acceptance_claim"]
print(claim["statement"])
ok = claim["claimable"] and claim["proven"] == claim["total"] and d["summary"]["unverified_local"] == 0
if not ok:
    for row in d.get("rows", []) or []:
        if row.get("local_status") != "VERIFIED_LOCAL":
            print("  not proven:", row.get("row_id") or row.get("id") or row.get("use_case_id"), row.get("local_status"))
sys.exit(0 if ok else 1)
'
