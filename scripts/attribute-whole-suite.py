#!/usr/bin/env python3
"""Plant one mutation, run the WHOLE suite, revert, report every named failure.

The dispatch sweep scored each mutation against its own row's verifier. A rule
defended somewhere else in the repo therefore reads as unproven. This harness
answers the prior question — did ANYTHING in the repo notice? — so a survivor
can be classified as an ATTRIBUTION GAP (some other suite caught it; the row's
verifier is pointed at the wrong thing) or a REAL HOLE (nothing caught it).

Same integrity gates as scripts/mutate.py: canary before and after, tree clean
before and after, failure NAMES captured rather than only exit codes.
"""
import json
import os
import re
import subprocess
import sys
import time

REPO = os.environ["MUT_REPO"]
CANARY = "/tmp/cowork-must-not-exist"
BASELINE_FAILURES = {"keeps a dispatch alive after its caller exits"}


def sh(cmd, timeout=5400):
    p = subprocess.run(cmd, shell=True, cwd=REPO, capture_output=True,
                       text=True, timeout=timeout)
    return p.returncode, p.stdout + p.stderr


def tree_clean():
    _, out = sh("git status --porcelain -- Sources/")
    return out.strip() == ""


def failures(output):
    names = set()
    for m in re.finditer(r'Test (?:case )?[\'"]?([A-Za-z0-9_ ]+?)[\'"]? recorded an issue', output):
        names.add(m.group(1).strip().strip('"'))
    for m in re.finditer(r'✘ Test (.+?) failed', output):
        names.add(m.group(1).strip().strip('"'))
    # the aggregate line is not a test
    return {n for n in names if not n.startswith("run with")}


def suites(output):
    return sorted({m.group(1) for m in re.finditer(r'✘ Suite (.+?) failed', output)})


def plant(path, find, replace):
    full = os.path.join(REPO, path)
    src = open(full).read()
    n = src.count(find)
    if n != 1:
        return False, f"find-string appears {n} times, need exactly 1"
    open(full, "w").write(src.replace(find, replace))
    return True, "planted"


def one(mut, logdir):
    rec = {"id": mut["id"], "row": mut["row"], "file": mut["file"],
           "area": mut.get("area")}
    if os.path.exists(CANARY):
        rec["result"] = "ABORT"; rec["why"] = "canary present before"; return rec
    if not tree_clean():
        rec["result"] = "ABORT"; rec["why"] = "tree dirty before"; return rec

    ok, why = plant(mut["file"], mut["find"], mut["replace"])
    if not ok:
        sh(f"git checkout -- {mut['file']!r}")
        rec["result"] = "ABORT"; rec["why"] = why; return rec

    t = time.time()
    code, out = sh("swift test 2>&1")
    rec["seconds"] = round(time.time() - t, 1)
    rec["mutant_exit"] = code
    open(os.path.join(logdir, f"{mut['id']}.log"), "w").write(out)

    named = failures(out)
    rec["all_failures"] = sorted(named)
    rec["failing_suites"] = suites(out)
    new = named - BASELINE_FAILURES
    rec["new_failures"] = sorted(new)
    rec["build_broke"] = ("error:" in out and code != 0 and not named)

    rec["canary_after"] = os.path.exists(CANARY)
    if rec["canary_after"]:
        os.remove(CANARY)

    sh(f"git checkout -- {mut['file']!r}")
    rec["clean_after_revert"] = tree_clean()

    if rec["build_broke"]:
        rec["result"] = "BUILD_BROKE"
    elif new:
        rec["result"] = "ATTRIBUTION_GAP"   # something else in the repo caught it
    else:
        rec["result"] = "REAL_HOLE"         # nothing anywhere noticed
    return rec


if __name__ == "__main__":
    muts = json.load(open(sys.argv[1]))
    logdir = sys.argv[2]
    os.makedirs(logdir, exist_ok=True)
    out_path = os.environ["MUT_OUT"]
    done = set()
    if os.path.exists(out_path):
        for line in open(out_path):
            try:
                done.add(json.loads(line)["id"])
            except Exception:
                pass
    for m in muts:
        if m["id"] in done:
            continue
        r = one(m, logdir)
        with open(out_path, "a") as f:
            f.write(json.dumps(r) + "\n")
        print(f"{r['result']:16} {r['id']:7} {r['row']}\n"
              f"                 exit={r.get('mutant_exit')} clean={r.get('clean_after_revert')} "
              f"canary={r.get('canary_after')} secs={r.get('seconds')} {r.get('why','')}\n"
              f"                 new: {r.get('new_failures')}", flush=True)
