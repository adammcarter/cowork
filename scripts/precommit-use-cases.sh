#!/usr/bin/env bash
# Are the use cases still valid? Asked on every commit, in under two seconds.
#
# NOT a test run. It never executes a journey — that is `uc verify`, and it is
# far too slow to sit in front of a commit. This asks the cheap question that
# was going unasked: are the rows structurally sound, do their bindings still
# point at code that exists, and does anything CLAIM to be proven with nothing
# behind it.
#
# It exists because of a specific failure, and the failure was silence. The
# matrix read "0 of 70 proven" for the life of the project because the verifier
# was a stub, and nothing anywhere said so. A row that worked and a row that was
# broken read identically. Every check below turns one of those silences into a
# sentence.
#
# BLOCKS on things that are wrong now. WARNS on things that need re-verifying —
# a code change making a row stale is normal and healthy, and a hook that
# blocked on it would be a hook everybody passes --no-verify to.
set -uo pipefail

cd "$(git rev-parse --show-toplevel)"
fail=0
say() { printf '%s\n' "$*" >&2; }

command -v uc >/dev/null || { say "use-cases: uc not installed — skipping"; exit 0; }

# 1 — the rows are structurally sound. A malformed yml that lands is one every
#     later command has to cope with.
if ! uc matrix validate --json >/tmp/uc-validate.$$ 2>&1; then
    say "✘ use-cases: the matrix does not validate."
    /usr/bin/python3 -c '
import json,sys
d=json.load(open("/tmp/uc-validate.'"$$"'"))["data"]
for f in d.get("files",[]):
    if f.get("status")!="loaded": print("   ",f["path"],"->",f["status"],file=sys.stderr)
' 2>/dev/null || true
    fail=1
fi
rm -f /tmp/uc-validate.$$

# 2 — bindings still point at code that is there. `uc scan` also reports rows
#     that have gone STALE; those are NOT blocked, because a code change making
#     a row stale is the system working.
uc scan --json >/tmp/uc-scan.$$ 2>&1 || true
/usr/bin/python3 - "$$" <<'PY' || fail=1
import json, sys
try:
    d = json.load(open(f"/tmp/uc-scan.{sys.argv[1]}"))["data"]
except Exception as e:
    print(f"✘ use-cases: scan produced nothing readable ({e})", file=sys.stderr)
    sys.exit(1)
errors = d.get("integrity_errors") or []
if errors:
    print("✘ use-cases: bindings are broken.", file=sys.stderr)
    for e in errors[:5]:
        print(f"    {e.get('code')}: {e.get('row_id')} — {e.get('message','')}", file=sys.stderr)
        if e.get("remediation"):
            print(f"      fix: {e['remediation']}", file=sys.stderr)
    sys.exit(1)
s = d.get("status", {}).get("summary", {})
stale = s.get("stale_local", 0)
if stale:
    print(f"⚠ use-cases: {stale} row(s) need re-verifying — uc verify --row <id>", file=sys.stderr)
PY
rm -f /tmp/uc-scan.$$

# 3 — the proof ledger has not been rewritten underneath us.
uc validate-ledger --json >/dev/null 2>&1 || { say "✘ use-cases: the ledger is not append-only."; fail=1; }

# 4 — the check this project needed and did not have. A row marked `active`
#     says "this behaviour exists and can be proven". Without a journey there is
#     nothing to prove it WITH, and `uc verify` fails for a reason that reads
#     like a defect in the product. That confusion cost a day.
/usr/bin/python3 - <<'PY' || fail=1
import glob, os, re, sys

journeys = {}
tsv = "use-cases/verifiers/journeys.tsv"
if os.path.exists(tsv):
    for line in open(tsv):
        if line.strip() and "\t" in line:
            slug, suite = line.rstrip("\n").split("\t", 1)
            journeys[slug.strip()] = suite.strip()

suites = set()
for path in glob.glob("Tests/**/*.swift", recursive=True):
    suites.update(re.findall(r"struct\s+(\w+)\s*[:{]", open(path, errors="ignore").read()))

naked, missing = [], []
for path in glob.glob("use-cases/*.yml"):
    text = open(path, errors="ignore").read()
    for block in re.split(r"\n  - id: ", text)[1:]:
        row = block.split("\n", 1)[0].strip()
        lifecycle = re.search(r"lifecycle:\s*(\w+)", block)
        if lifecycle and lifecycle.group(1) == "active" and row not in journeys:
            naked.append(row)

# A verifier is a SwiftPM `--filter` REGEX, and `run.sh` says so out loud —
# so `SuiteA|SuiteB` is one row answered at two layers, which is how a row
# keeps a unit suite while gaining a journey. Compared whole, such a line reads
# as a suite nobody wrote and blocks the commit that repairs the row.
#
# EVERY alternative has to exist, which is stricter than the whole-string
# compare it replaces: a filter naming three suites is now three checks, and a
# typo in any one of them silently narrows what the row is verified by.
for slug, suite in journeys.items():
    for alternative in suite.split("|"):
        if alternative.strip() not in suites:
            missing.append((slug, alternative.strip()))

if naked:
    print("✘ use-cases: row(s) marked `active` with no journey to prove them:", file=sys.stderr)
    for row in naked[:5]:
        print(f"    {row}", file=sys.stderr)
    print("    Either write the journey and add it to journeys.tsv, or set", file=sys.stderr)
    print("    the row back to `lifecycle: planned` and say what is missing.", file=sys.stderr)
if missing:
    print("✘ use-cases: journeys.tsv names suites that do not exist:", file=sys.stderr)
    for slug, suite in missing[:5]:
        print(f"    {slug} -> {suite}", file=sys.stderr)
sys.exit(1 if (naked or missing) else 0)
PY

# 5 — advisory, never a block: what this commit touches and therefore owes a
#     re-verify. Knowing is the point; stopping the commit is not.
uc impact --staged --json 2>/dev/null | /usr/bin/python3 -c '
import json, sys
try: d = json.load(sys.stdin)["data"]
except Exception: sys.exit(0)
rows = d.get("impacted") or d.get("impacted_rows") or []
if rows:
    names = [r.get("row_id", r) if isinstance(r, dict) else r for r in rows]
    print(f"  use-cases: this commit touches {len(names)} bound behaviour(s):", file=sys.stderr)
    for n in names[:5]: print(f"    {n}", file=sys.stderr)
' 2>/dev/null || true

exit $fail
