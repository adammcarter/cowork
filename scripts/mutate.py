#!/usr/bin/env python3
"""Plant one mutation, run only that row's verifier, revert, report.

Serial by construction: one mutation in the tree at a time, a green control on
BOTH sides, and the failure TEXT captured rather than only the exit code.

The exit code alone cannot tell a real catch from a starved test process. Under
load this suite has descheduled a test for six to fourteen seconds, and a
timeout failure looks exactly like a caught mutation from the outside. So the
red is only credited when the run names a failing test; a run that dies without
naming one is INCONCLUSIVE and is never counted as a catch.
"""
import json
import subprocess
import sys
import time
import os
import re

# The worktree being measured. `MUT_REPO` names it. When unset, the repository
# that holds this script — parent of `scripts/` — not a hardcoded path that
# can outlive the tree it named.
_SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
_DEFAULT_REPO = os.path.dirname(_SCRIPT_DIR)
REPO = os.environ.get("MUT_REPO", _DEFAULT_REPO)
CANARY = "/tmp/cowork-must-not-exist"


def sh(cmd, timeout=1800):
    started = time.time()
    p = subprocess.run(cmd, shell=True, cwd=REPO, capture_output=True,
                       text=True, timeout=timeout)
    return p.returncode, p.stdout + p.stderr, time.time() - started


def tree_clean():
    """No modification anywhere under Sources/.

    Every mutation is planted in Sources/ and reverted with `git checkout`, so
    this is the invariant that matters: the target must be pristine before the
    plant or the revert restores something other than what was there, and
    pristine after or something was left behind. Test files are deliberately
    NOT covered — repairing a row edits Tests/, and that work is in flight while
    the sweep runs.
    """
    _, out, _ = sh("git status --porcelain -- Sources/")
    return out.strip() == ""


def failures(output):
    """The named failing tests in a swift-testing run."""
    names = set()
    for m in re.finditer(r'Test (?:case )?[\'"]?([A-Za-z0-9_ ]+?)[\'"]? recorded an issue', output):
        names.add(m.group(1).strip())
    for m in re.finditer(r'✘ Test (.+?) failed', output):
        names.add(m.group(1).strip())
    return names


def issue_count(output):
    m = re.findall(r'with (\d+) issue', output)
    return sum(int(x) for x in m) if m else 0


def run_row(suite):
    return sh(f'swift test --filter {suite!r}')


def plant(path, find, replace):
    full = os.path.join(REPO, path)
    src = open(full).read()
    if src.count(find) != 1:
        return False, f"find-string appears {src.count(find)} times, need exactly 1"
    open(full, "w").write(src.replace(find, replace))
    return True, "planted"


def revert(path):
    sh(f"git checkout -- {path!r}")


def verifier_for(row):
    """The suite `uc verify --row` would actually run, read from journeys.tsv.

    Never the `suite` recorded in a mutation file: repairing a row can UPGRADE
    its verifier from a unit suite to a journey, and a sweep that kept running
    the old suite would be measuring a verifier the gate no longer consults.
    """
    tsv = os.path.join(REPO, "use-cases/verifiers/journeys.tsv")
    for line in open(tsv):
        parts = line.rstrip("\n").split("\t")
        if len(parts) == 2 and parts[0] == row:
            return parts[1]
    return None


def one(mut, verbose=True):
    row, path = mut["row"], mut["file"]
    suite = verifier_for(row) or mut["suite"]
    rec = {"id": mut.get("id"), "row": row, "suite": suite, "file": path}

    # An EQUIVALENT mutant changes no observable behaviour, so no test can catch
    # it and running it reports SURVIVED forever. Counting that as a survivor
    # makes the milestone's one number — mutation survival — permanently wrong in
    # the pessimistic direction, and invites somebody to "fix" it by writing a
    # test that cannot fail, which is worse than no test because it is counted.
    #
    # Marking one is a CLAIM and the dangerous direction is obvious: it is the
    # move that makes an inconvenient survivor disappear. So the entry has to
    # carry the measurement that earns it, in `equivalent_evidence`, and it is
    # reported here rather than silently skipped.
    if mut.get("equivalent"):
        rec["result"] = "EQUIVALENT"
        rec["why"] = mut.get("equivalent_evidence", "MARKED EQUIVALENT WITH NO EVIDENCE")
        return rec

    if os.path.exists(CANARY):
        rec["result"] = "ABORT"; rec["why"] = "canary present before"; return rec
    if not tree_clean():
        rec["result"] = "ABORT"; rec["why"] = "tree dirty before"; return rec

    code, out, secs = run_row(suite)
    rec["baseline_exit"] = code
    rec["baseline_seconds"] = round(secs, 1)
    if code != 0:
        rec["result"] = "ABORT"; rec["why"] = "baseline not green"
        rec["baseline_failures"] = sorted(failures(out))
        return rec
    if "No matching test cases were run" in out:
        rec["result"] = "ABORT"; rec["why"] = f"filter {suite} matches nothing"
        return rec

    ok, why = plant(path, mut["find"], mut["replace"])
    if not ok:
        revert(path)
        rec["result"] = "ABORT"; rec["why"] = why; return rec

    code, out, secs = run_row(suite)
    rec["mutant_exit"] = code
    rec["mutant_seconds"] = round(secs, 1)
    named = sorted(failures(out))
    rec["mutant_failures"] = named
    rec["mutant_issues"] = issue_count(out)
    build_broke = "error:" in out and code != 0 and not named
    rec["mutant_build_broke"] = build_broke

    # RECORDED, then CLEARED, then the post-control runs. The canary is
    # evidence about the mutation that just ran, so it is read here — before
    # anything else can touch it — and removed here too. Leaving it for the
    # next mutation's start-gate to find turned one real breach (srt01, a
    # backend smuggled into config.toml after startup that ran a real worker)
    # into 55 consecutive ABORTs, which is a sweep reporting a fact about
    # itself. The gate that refuses to START dirty stays exactly as it is: it
    # is what makes this record mean "THIS mutation created it".
    rec["canary_after"] = os.path.exists(CANARY)
    if rec["canary_after"]:
        os.remove(CANARY)

    revert(path)

    code2, out2, secs2 = run_row(suite)
    rec["post_exit"] = code2
    rec["clean_after_revert"] = tree_clean()

    if rec["mutant_exit"] == 0:
        rec["result"] = "SURVIVED"
    elif build_broke:
        rec["result"] = "BUILD_BROKE"
    elif not named:
        rec["result"] = "INCONCLUSIVE"
        rec["why"] = "red with no named failing test — cannot rule out starvation"
    elif code2 != 0:
        rec["result"] = "INCONCLUSIVE"
        rec["why"] = "post-revert control not green"
    else:
        rec["result"] = "CAUGHT"
    return rec


if __name__ == "__main__":
    muts = json.load(open(sys.argv[1]))
    if isinstance(muts, dict):
        muts = muts["mutations"]
    only = sys.argv[2] if len(sys.argv) > 2 else None
    out_path = os.environ.get("MUT_OUT")
    results = []
    for m in muts:
        if only and m.get("id") != only and m.get("row") != only:
            continue
        r = one(m)
        results.append(r)
        if out_path:
            with open(out_path, "a") as f:
                f.write(json.dumps(r) + "\n")
        # Compact on stdout, whole record to MUT_OUT. The failure NAMES are the
        # evidence a red was the mutation and not a starved process, so one is
        # always shown — but the full list runs to dozens of lines per
        # parameterised arm and drowns the sweep it is meant to document.
        witness = (r.get("mutant_failures") or ["-"])[0]
        print(f"{r['result']:12} {str(r.get('id')):5} {r['row']}\n"
              f"             base={r.get('baseline_exit')} mut={r.get('mutant_exit')} "
              f"post={r.get('post_exit')} clean={r.get('clean_after_revert')} "
              f"canary={r.get('canary_after')} {r.get('why','')}\n"
              f"             red: {witness[:150]}", flush=True)
    caught = sum(1 for r in results if r["result"] == "CAUGHT")
    surv = sum(1 for r in results if r["result"] == "SURVIVED")
    equiv = [r for r in results if r["result"] == "EQUIVALENT"]
    other = [r for r in results
             if r["result"] not in ("CAUGHT", "SURVIVED", "EQUIVALENT")]
    # Equivalents are OUT of the planted denominator — nothing was planted for
    # them — and named separately so the survival number is read against the
    # mutations that could actually have been caught.
    print(f"\n== planted {len(results) - len(equiv)}  caught {caught}  survived {surv}  "
          f"other {len(other)}  equivalent {len(equiv)}", flush=True)
    for r in other:
        print(f"   {r['result']}: {r.get('id')} {r.get('why','')}", flush=True)
    for r in equiv:
        print(f"   EQUIVALENT: {r.get('id')} {r['row']}\n"
              f"      {r.get('why','')[:300]}", flush=True)
