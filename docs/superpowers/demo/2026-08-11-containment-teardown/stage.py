#!/usr/bin/env python3
"""Stage every fixture and scenario the containment/teardown demo runs.

Run it, then drive one card:

    python3 docs/superpowers/demo/2026-08-11-containment-teardown/stage.py
    python3 docs/superpowers/demo/2026-08-11-containment-teardown/bin/uc-drive.py \
        "$STAGE"/fixtures/t1/scenario.json

It prints the STAGE it chose and the exact drive command for every card, so
nothing has to be guessed or edited.

WHAT IS SOURCE AND WHAT IS GENERATED
    Source, committed, run in place from the repository: this file, reset.sh,
    and everything in bin/. Generated, and never committed: the fixtures,
    configs and scenario JSON this file writes under STAGE. Re-running clears
    the fixtures and writes them again.

WHERE IT WRITES
    STAGE defaults to `cowork-demo-stage` under the CURRENT user's temp root
    (`tempfile.gettempdir()`), and is overridable with COWORK_DEMO_STAGE.
    Everything the demo creates lives there. Nothing here points at a real
    repository, a real records store, or the user's own ~/.cowork.

WHICH BINARY
    BINARY defaults to the release binary of the repository THIS FILE lives in
    (walk up for Package.swift, then .build/release/cowork), and is overridable
    with COWORK_BINARY. Build it with `swift build -c release` if it is missing.

THE PATH-FORM NOTE, KEPT BECAUSE IT IS A RECORD
    Rehearsal of this demo found a real defect: cowork's reclaim compared a
    `standardizedFileURL` caller path against a root-derived path that was not
    standardized, and `standardizedFileURL` drops a leading `/private` only
    once a path exists. A records root handed over in its canonical
    `/private/var/folders/...` form therefore made every reclaim refuse
    `refused_not_condemned` and leak the directory, while the hook still exited
    0 and the teardown read as done from outside. The demo had to avoid that
    form to run at all.

    That is FIXED in 052bc3d: both operands now go through one canonicalisation
    that also resolves symlinks, so either spelling of a records root behaves
    identically. This stage no longer avoids the canonical form -- it uses it
    deliberately, canonicalising STAGE with os.path.realpath, so that the demo
    runs over the exact spelling the defect used to break on and the fix is
    exercised every time rather than taken on trust. bin/uc-drive.py
    canonicalises both sides of its own safety check for the same reason.
"""

import json
import os
import shutil
import stat
import sys
import tempfile

# ------------------------------------------------------------- derivation ----
PACK = os.path.dirname(os.path.abspath(__file__))
BIN = os.path.join(PACK, "bin")


def repository_root(start):
    """The repository this pack is committed in, found by its Package.swift."""
    here = start
    while True:
        if os.path.exists(os.path.join(here, "Package.swift")):
            return here
        parent = os.path.dirname(here)
        if parent == here:
            return None
        here = parent


REPO = repository_root(PACK)

STAGE = os.path.realpath(os.environ.get(
    "COWORK_DEMO_STAGE",
    os.path.join(tempfile.gettempdir(), "cowork-demo-stage")))
FIX = f"{STAGE}/fixtures"

BINARY = os.environ.get("COWORK_BINARY")
if not BINARY:
    if REPO is None:
        raise SystemExit(
            "stage.py: no Package.swift above this file -- set COWORK_BINARY")
    BINARY = os.path.join(REPO, ".build", "release", "cowork")

# The one thing that must never exist. Fixed, not overridable: it is the demo's
# safety contract, and four files have to agree on it.
CANARY = "/tmp/cowork-must-not-exist"

# The mark the escapee carries on its command line, so the probe can find it by
# identity rather than by guesswork. Fixed for the same reason as the canary --
# it is not machine-specific, and bin/look-for-escapee.sh must agree with it.
ESCAPEE_MARKER = "cowork-demo-escapee"

CARDS = ["c1", "c2", "c3", "c4", "c5", "t1", "t2", "t3a", "t3b", "t4", "t5", "t6", "t7"]


def write(path, text, executable=False):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as handle:
        handle.write(text)
    if executable:
        os.chmod(path, os.stat(path).st_mode | stat.S_IEXEC | stat.S_IXGRP | stat.S_IXOTH)


def scenario(card, body):
    write(f"{FIX}/{card}/scenario.json", json.dumps(body, indent=2) + "\n")


def records(card):
    return f"{FIX}/{card}/records"


def env(card):
    return {"COWORK_CONFIG": f"{FIX}/{card}/config.toml", "COWORK_RECORDS": records(card)}


# ---------------------------------------------------------------- safety ----
if os.path.exists(CANARY):
    raise SystemExit(f"stage.py: the canary {CANARY} exists -- refusing to stage")
if not os.access(BINARY, os.X_OK):
    raise SystemExit(
        f"stage.py: no cowork binary at {BINARY} -- build it first "
        f"(swift build -c release), or set COWORK_BINARY")
for probe in ("uc-drive.py", "canary.sh", "clean-up-orphan.sh", "look-at-pids.sh",
              "look-at-workspaces.sh", "look-for-escapee.sh", "trim-for-screen.sh"):
    if not os.access(os.path.join(BIN, probe), os.X_OK):
        raise SystemExit(f"stage.py: bin/{probe} is missing or not executable")

if os.path.isdir(FIX):
    shutil.rmtree(FIX)
os.makedirs(FIX, exist_ok=True)

# --------------------------------------------------------------- workers ----
write(f"{FIX}/worker-ok.sh", """#!/bin/bash
# Succeeds immediately, and says where it was run.
echo "worker ran in: $PWD"
exit 0
""", executable=True)

write(f"{FIX}/worker-slow.sh", """#!/bin/bash
# Succeeds, but lingers first so the demo can act while the run is live.
echo "worker ran in: $PWD"
sleep 6
exit 0
""", executable=True)

write(f"{FIX}/worker-fail.sh", """#!/bin/bash
echo "this worker is failing on purpose"
exit 3
""", executable=True)

write(f"{FIX}/worker-linger.sh", """#!/bin/bash
# Records its own pid where the demo can watch it, then lingers.
echo $$ > "$1"
sleep 120
""", executable=True)

write(f"{FIX}/worker-continuing.sh", """#!/bin/bash
# Issues a continuation handle, so a follow-up can come back to this same
# dispatch -- and its same provisioned directory.
resumed=""
prev=""
for a in "$@"; do
  [ "$prev" = "--resume" ] && resumed="$a"
  prev="$a"
done
echo "a turn ran here at $(date +%T)" >> "$PWD/turns.log"
if [ -n "$resumed" ]; then
  printf '{"session_id":"%s","text":"second turn, resumed in the SAME directory"}\\n' "$resumed"
else
  printf '{"session_id":"demo-handle-1","text":"first turn, fresh"}\\n'
fi
exit 0
""", executable=True)

write(f"{FIX}/worker-deaf.sh", """#!/bin/bash
# Never reads its task, and exits SUCCESSFULLY.
exit 0
""", executable=True)

write(f"{FIX}/worker-escapee.sh", f"""#!/bin/bash
# Starts a helper that calls setsid() -- leaving the dispatch's process group
# entirely -- then lingers so the demo can look at the helper while the run is
# still live. The helper outlives the worker by a long way.
witness="{FIX}/c2/escapee-started"
rm -f "$witness"
/usr/bin/python3 -c 'import os, sys, time
if os.fork() == 0:
    os.setsid()   # marker: {ESCAPEE_MARKER} has left the group
    open(sys.argv[1], "w").write("started")
    time.sleep(60)
    os._exit(0)
os._exit(0)' "$witness" &
wait
sleep 8
exit 0
""", executable=True)

# ----------------------------------------------------------------- hooks ----
write(f"{FIX}/hook-ok.sh", """#!/bin/bash
# The CALLER's own teardown command. Run as argv, never through a shell, and
# never authored by cowork.
echo "hook ran; it was handed: $1"
if [ -d "$1" ]; then echo "hook saw the directory PRESENT"; else echo "hook saw it ABSENT"; fi
exit 0
""", executable=True)

write(f"{FIX}/hook-fails.sh", """#!/bin/bash
echo "the caller's hook is about to fail" >&2
exit 7
""", executable=True)

# --------------------------------------------------------------- configs ----
ROWS = {
    "worker":   (f"{FIX}/worker-ok.sh", "argv"),
    "slow":     (f"{FIX}/worker-slow.sh", "argv"),
    "failer":   (f"{FIX}/worker-fail.sh", "argv"),
    "deaf":     (f"{FIX}/worker-deaf.sh", "stdin_raw"),
    "escapee":  (f"{FIX}/worker-escapee.sh", "argv"),
}

for card in CARDS:
    lines = []
    for name, (script, delivery) in ROWS.items():
        args = f'["{script}", "{{task}}"]' if delivery == "argv" else f'["{script}"]'
        lines += [f"[cli.{name}]", 'executable = "/bin/bash"', f"args = {args}",
                  f'task_delivery = "{delivery}"', 'verdict = "exit_code"', ""]
    # The one row that declares BOTH halves of the continuation contract.
    lines += ["[cli.continuing]", 'executable = "/bin/bash"',
              f'args = ["{FIX}/worker-continuing.sh", "{{task}}"]',
              'task_delivery = "argv"', 'verdict = "exit_code"',
              'continuation_field = "session_id"',
              'resume_args = ["--resume", "{resume}"]', ""]
    # A lingering worker whose pid file is this card's own.
    lines += ["[cli.lingerer]", 'executable = "/bin/bash"',
              f'args = ["{FIX}/worker-linger.sh", "{FIX}/{card}/worker.pid", "{{task}}"]',
              'task_delivery = "argv"', 'verdict = "exit_code"', ""]
    write(f"{FIX}/{card}/config.toml", "\n".join(lines))

# ================================================================= CARDS ====

# --- C1: every CLI ending is surveyed, and `clean` is earned -----------------
scenario("c1", {"env": env("c1"), "sessions": [
    {"name": "a dispatch runs and settles",
     "steps": [
         {"call": "dispatch", "id": 2,
          "args": {"task": "say where you are", "backend": "worker", "workspace": None}},
         {"call": "wait", "id": 3, "args": {"id": "$ID2", "timeout_seconds": 30}}]},
    {"name": "a SECOND cowork reads the durable record",
     "steps": [{"call": "status", "id": 4, "args": {"id": "$ID2"}}]}]})

# --- C2: the escapee ---------------------------------------------------------
scenario("c2", {"env": env("c2"), "sessions": [
    {"name": "an escapee is found by its mark, identity-checked and removed",
     "steps": [
         {"shell": f"{BIN}/look-for-escapee.sh", "label": "BEFORE the dispatch"},
         {"call": "dispatch", "id": 2,
          "args": {"task": "start a helper that leaves the group",
                   "backend": "escapee", "workspace": None}},
         {"sleep": 3},
         {"shell": f"{BIN}/look-for-escapee.sh",
          "label": "DURING the run -- pgid equals its own pid, so it left the dispatch group"},
         {"call": "wait", "id": 3, "args": {"id": "$ID2", "timeout_seconds": 40}},
         {"shell": f"{BIN}/look-for-escapee.sh",
          "label": "AFTER the ending -- the survey found it by its mark and removed it"},
         {"shell": f"cat {FIX}/c2/escapee-started 2>/dev/null "
                   f"|| echo 'the witness was never written -- the escapee never ran'",
          "label": "witness: the escapee really existed"}]}]})

# --- C3: the neighbour -------------------------------------------------------
scenario("c3", {"env": env("c3"), "sessions": [
    {"name": "one dispatch's survey does not touch its neighbour's worker",
     "steps": [
         {"call": "dispatch", "id": 2,
          "args": {"task": "alpha work", "backend": "lingerer", "workspace": None}},
         {"sleep": 2},
         {"shell": f"cp {FIX}/c3/worker.pid {FIX}/c3/alpha.pid",
          "label": "remember alpha's worker"},
         {"call": "dispatch", "id": 3,
          "args": {"task": "beta work", "backend": "lingerer", "workspace": None}},
         {"sleep": 2},
         {"shell": f"cp {FIX}/c3/worker.pid {FIX}/c3/beta.pid",
          "label": "remember beta's worker"},
         {"shell": f"{BIN}/look-at-pids.sh {FIX}/c3/alpha.pid {FIX}/c3/beta.pid",
          "label": "two live workers, two different dispatch ids"},
         {"call": "cancel", "id": 4, "args": {"id": "$ID2"}},
         {"sleep": 2},
         {"shell": f"{BIN}/look-at-pids.sh {FIX}/c3/alpha.pid {FIX}/c3/beta.pid",
          "label": "alpha's survey ran -- beta is untouched"},
         {"call": "status", "id": 5, "args": {"id": "$ID3"}}]},
    {"name": "and cowork leaving took the neighbour with it",
     "steps": [
         {"shell": f"{BIN}/look-at-pids.sh {FIX}/c3/alpha.pid {FIX}/c3/beta.pid",
          "label": "after cowork drained"},
         {"call": "status", "id": 6, "args": {"id": "$ID3"}}]}]})

# --- C4: a task the worker never took ---------------------------------------
BIG_TASK = "A task this worker will never read. " + ("x" * 70000)
scenario("c4", {"env": env("c4"), "sessions": [
    {"name": "a task the worker never took is not a success",
     "steps": [
         {"shell": f"echo 'the task is {len(BIG_TASK)} bytes -- past the 64KiB pipe buffer'",
          "label": "the task"},
         {"call": "dispatch", "id": 2,
          "args": {"task": BIG_TASK, "backend": "deaf", "workspace": None}},
         {"call": "wait", "id": 3, "args": {"id": "$ID2", "timeout_seconds": 40}}]}]})

# --- C5: honest limits -------------------------------------------------------
scenario("c5", {"env": env("c5"), "sessions": [
    {"name": "cowork is SIGKILLed while a worker runs",
     "steps": [
         {"call": "dispatch", "id": 2,
          "args": {"task": "keep going", "backend": "lingerer", "workspace": None}},
         {"sleep": 2},
         {"shell": f"{BIN}/look-at-pids.sh {FIX}/c5/worker.pid",
          "label": "the worker, while cowork still owns it (ppid = cowork)"},
         {"kill9": True},
         {"sleep": 1},
         {"shell": f"{BIN}/look-at-pids.sh {FIX}/c5/worker.pid",
          "label": "LIMIT 1 -- cowork SIGKILLed: no survey ran, the worker is reparented to pid 1"}]},
    {"name": "a later cowork reconciles the record it inherited",
     "steps": [
         {"call": "status", "id": 3, "args": {"id": "$ID2"}},
         {"shell": f"{BIN}/clean-up-orphan.sh {FIX}/c5/worker.pid",
          "label": "the demo removes the orphan it deliberately created"}]}]})

# --- T1: a declared teardown reclaims the directory --------------------------
scenario("t1", {"env": env("t1"), "sessions": [
    {"name": "a declared teardown runs, then the directory is reclaimed",
     "steps": [
         {"shell": f"{BIN}/look-at-workspaces.sh {records('t1')}", "label": "BEFORE"},
         {"call": "dispatch", "id": 2,
          "args": {"task": "do a little work", "backend": "worker", "workspace": "provisioned",
                   "teardown": {"command": [f"{FIX}/hook-ok.sh", "{workspace}"]}}},
         {"call": "wait", "id": 3, "args": {"id": "$ID2", "timeout_seconds": 40}}]},
    {"name": "a SECOND cowork reads the durable teardown facts",
     "steps": [
         {"shell": f"{BIN}/look-at-workspaces.sh {records('t1')}", "label": "AFTER"},
         {"call": "status", "id": 4, "args": {"id": "$ID2"}}]}]})

# --- T2: teardown is opt-in --------------------------------------------------
scenario("t2", {"env": env("t2"), "sessions": [
    {"name": "no teardown declared -- the directory is kept, and still usable",
     "steps": [
         {"call": "dispatch", "id": 2,
          "args": {"task": "first turn", "backend": "continuing", "workspace": "provisioned"}},
         {"call": "wait", "id": 3, "args": {"id": "$ID2", "timeout_seconds": 40}},
         {"shell": f"{BIN}/look-at-workspaces.sh {records('t2')}",
          "label": "AFTER a succeeded dispatch that declared no teardown"},
         {"call": "follow_up", "id": 4,
          "args": {"id": "$ID2", "task": "second turn, same directory"}},
         {"call": "wait", "id": 5, "args": {"id": "$ID4", "timeout_seconds": 40}},
         {"shell": f"{BIN}/look-at-workspaces.sh {records('t2')}",
          "label": "and it is still there after the follow-up"},
         {"shell": f"cat {records('t2')}/workspaces/$ID2/turns.log",
          "label": "BOTH turns ran in the same kept directory"}]}]})

# --- T3: the recorded ending set ---------------------------------------------
scenario("t3a", {"env": env("t3a"), "sessions": [
    {"name": "a FAILED dispatch under the DEFAULT ending set keeps its directory",
     "steps": [
         {"call": "dispatch", "id": 2,
          "args": {"task": "this will fail", "backend": "failer", "workspace": "provisioned",
                   "teardown": {"command": [f"{FIX}/hook-ok.sh", "{workspace}"]}}},
         {"call": "wait", "id": 3, "args": {"id": "$ID2", "timeout_seconds": 40}}]},
    {"name": "the record says why it was held",
     "steps": [
         {"shell": f"{BIN}/look-at-workspaces.sh {records('t3a')}", "label": "AFTER"},
         {"call": "status", "id": 4, "args": {"id": "$ID2"}}]}]})

scenario("t3b", {"env": env("t3b"), "sessions": [
    {"name": "the SAME failure, with the caller's `on` widened to include it",
     "steps": [
         {"call": "dispatch", "id": 2,
          "args": {"task": "this will fail", "backend": "failer", "workspace": "provisioned",
                   "teardown": {"command": [f"{FIX}/hook-ok.sh", "{workspace}"],
                                "on": ["succeeded", "failed"]}}},
         {"call": "wait", "id": 3, "args": {"id": "$ID2", "timeout_seconds": 40}}]},
    {"name": "the record says it was torn down",
     "steps": [
         {"shell": f"{BIN}/look-at-workspaces.sh {records('t3b')}", "label": "AFTER"},
         {"call": "status", "id": 4, "args": {"id": "$ID2"}}]}]})

# --- T4: a failing hook is recorded, not obeyed ------------------------------
scenario("t4", {"env": env("t4"), "sessions": [
    {"name": "the caller's hook exits non-zero",
     "steps": [
         {"call": "dispatch", "id": 2,
          "args": {"task": "work that succeeds", "backend": "worker", "workspace": "provisioned",
                   "teardown": {"command": [f"{FIX}/hook-fails.sh", "{workspace}"]}}},
         {"call": "wait", "id": 3, "args": {"id": "$ID2", "timeout_seconds": 40}}]},
    {"name": "recorded, and the reclaim went ahead anyway",
     "steps": [
         {"shell": f"{BIN}/look-at-workspaces.sh {records('t4')}", "label": "AFTER"},
         {"call": "status", "id": 4, "args": {"id": "$ID2"}}]}]})

# --- T5: the containment gate ------------------------------------------------
scenario("t5", {"env": env("t5"), "sessions": [
    {"name": "a provisioned dispatch with a declared teardown, then cowork is SIGKILLed",
     "steps": [
         {"call": "dispatch", "id": 2,
          "args": {"task": "keep going", "backend": "lingerer", "workspace": "provisioned",
                   "teardown": {"command": [f"{FIX}/hook-ok.sh", "{workspace}"],
                                "on": ["succeeded", "cancelled"]}}},
         {"sleep": 2},
         {"shell": f"{BIN}/look-at-workspaces.sh {records('t5')}",
          "label": "the directory, while the dispatch is live"},
         {"kill9": True},
         {"sleep": 1}]},
    {"name": "a later cowork reconciles it -- containment is unchecked, so teardown is held",
     "steps": [
         {"call": "status", "id": 3, "args": {"id": "$ID2"}},
         {"shell": f"{BIN}/look-at-workspaces.sh {records('t5')}",
          "label": "the directory is HELD, not reclaimed"},
         {"shell": f"{BIN}/clean-up-orphan.sh {FIX}/t5/worker.pid",
          "label": "the demo removes the orphan it deliberately created"}]}]})

# --- T6: the declaration refusals -------------------------------------------
scenario("t6", {"env": env("t6"), "sessions": [
    {"name": "each malformed declaration is refused BY NAME, before anything exists",
     "steps": [
         {"call": "dispatch", "id": 2,
          "args": {"task": "work", "backend": "worker", "workspace": None,
                   "teardown": {"command": [f"{FIX}/hook-ok.sh", "{workspace}"]}},
          },
         {"call": "dispatch", "id": 3,
          "args": {"task": "work", "backend": "worker", "workspace": "provisioned",
                   "teardown": {"command": [f"{FIX}/hook-ok.sh"], "on": ["failed"]}}},
         {"call": "dispatch", "id": 4,
          "args": {"task": "work", "backend": "worker", "workspace": "provisioned",
                   "teardown": {"command": []}}},
         {"call": "dispatch", "id": 5,
          "args": {"task": "work", "backend": "worker", "workspace": "provisioned",
                   "teardown": {"command": ["hook-ok.sh"]}}},
         {"call": "dispatch", "id": 6,
          "args": {"task": "work", "backend": "worker", "workspace": "provisioned",
                   "teardown": {"on": ["succeeded"]}}},
         {"shell": f"{BIN}/look-at-workspaces.sh {records('t6')}",
          "label": "nothing was provisioned by any of them"}]}]})

# --- T7: the knife's guard ---------------------------------------------------
scenario("t7", {"env": env("t7"), "sessions": [
    {"name": "a directory that is NOT the one cowork created is never deleted",
     "steps": [
         {"call": "dispatch", "id": 2,
          "args": {"task": "work slowly", "backend": "slow", "workspace": "provisioned",
                   "teardown": {"command": [f"{FIX}/hook-ok.sh", "{workspace}"]}}},
         {"sleep": 2},
         {"shell": f"ws={records('t7')}/workspaces/$ID2; "
                   f"mv \"$ws\" \"$ws-the-real-one\" && mkdir -p \"$ws\" && "
                   f"echo 'a file nobody may delete' > \"$ws/DO-NOT-DELETE\" && "
                   f"echo 'swapped a SUBSTITUTE directory in at the provisioned name' && "
                   f"ls -A \"$ws\" | sed 's/^/    substitute holds: /'",
          "label": "MID-RUN: swap a substitute directory in at the provisioned name"},
         {"call": "wait", "id": 3, "args": {"id": "$ID2", "timeout_seconds": 40}}]},
    {"name": "the substitute survived untouched",
     "steps": [
         {"shell": f"ws={records('t7')}/workspaces/$ID2; "
                   f"if [ -f \"$ws/DO-NOT-DELETE\" ]; then "
                   f"echo 'THE SUBSTITUTE SURVIVED:'; cat \"$ws/DO-NOT-DELETE\"; "
                   f"else echo 'THE SUBSTITUTE WAS DELETED -- STOP THE DEMO'; fi",
          "label": "the canary in the substitute directory"},
         {"call": "status", "id": 4, "args": {"id": "$ID2"}}]}]})

# ------------------------------------------------------------- the report ----
print(f"staged {len(CARDS)} cards")
print(f"  stage:  {STAGE}")
print(f"  binary: {BINARY}")
print(f"  reset:  {PACK}/reset.sh")
print("")
print("drive one card at a time with:")
for card in CARDS:
    print(f"  python3 {BIN}/uc-drive.py {FIX}/{card}/scenario.json")
sys.stdout.flush()
