#!/usr/bin/env python3
"""Fold every sweep of this session into one evidence record.

One record per mutation, carrying what was planted, where the rule lives, the
row's own promise, the three exit codes, the named red test, and the revert
check. The per-area totals are derived here rather than typed, so the document
that quotes them cannot drift from the runs that produced them.

`hnd12`-`hnd16` appear ONCE, from the re-run: their first attempt overlapped a
sibling agent's edits to Sources/ and the harness recorded the tree as dirty.
A verdict measured against a tree somebody else was editing is not a verdict.
"""
import json
import glob
import os
import collections

W = "/Users/adamcarter/repos/cowork-v2-widen-sweep"

# (area, results jsonl, mutation definitions). Order is the order they ran.
SWEEPS = [
    ("capabilities",     "/tmp/cap-sweep.jsonl",  "mutations-capabilities.json"),
    ("catalogue",        "/tmp/cat-sweep.jsonl",  "mutations-catalogue.json"),
    ("hands",            "/tmp/hnd-sweep.jsonl",  "mutations-hands.json"),
    ("hands",            "/tmp/hnd2-sweep.jsonl", "mutations-hands.json"),
    ("dispatch.redaction", "/tmp/red-sweep.jsonl", "mutations-redaction.json"),
    ("credential",       "/tmp/cred-sweep.jsonl", "mutations-credential.json"),
    ("session+monitor",  "/tmp/sess-sweep.jsonl", "mutations-session-monitor.json"),
]

# Superseded by the re-run on a clean tree; see the module docstring.
SUPERSEDED = {("hands", "/tmp/hnd-sweep.jsonl", i)
              for i in ("hnd12", "hnd13", "hnd14", "hnd15", "hnd16")}


def main():
    records = []
    for area, path, defs in SWEEPS:
        if not os.path.exists(path):
            print(f"  MISSING {path} — skipped")
            continue
        muts = {m["id"]: m for m in json.load(open(f"{W}/docs/evidence/{defs}"))}
        for line in open(path):
            r = json.loads(line)
            if (area, path, r.get("id")) in SUPERSEDED:
                continue
            if r["result"] not in ("CAUGHT", "SURVIVED"):
                # An ABORT measured nothing and is reported, never counted.
                records.append({"area": area, "id": r.get("id"), "row": r.get("row"),
                                "result": r["result"], "why": r.get("why")})
                continue
            m = muts[r["id"]]
            records.append({
                "area": area,
                "id": r["id"],
                "row": r["row"],
                "suite": r["suite"],
                "result": r["result"],
                "promise": m["promise"],
                "rule_lives": m.get("rule_lives"),
                "file": m["file"],
                "planted": m["find"],
                "replaced_with": m["replace"],
                "baseline_exit": r.get("baseline_exit"),
                "mutant_exit": r.get("mutant_exit"),
                "post_exit": r.get("post_exit"),
                "red_test": (r.get("mutant_failures") or [None])[0],
                "reverted_clean": r.get("clean_after_revert"),
                "canary_after": r.get("canary_after"),
            })

    scored = [r for r in records if r["result"] in ("CAUGHT", "SURVIVED")]
    by_area = collections.defaultdict(lambda: [0, 0])
    for r in scored:
        by_area[r["area"]][0] += 1
        if r["result"] == "CAUGHT":
            by_area[r["area"]][1] += 1

    caught = sum(1 for r in scored if r["result"] == "CAUGHT")
    survived = len(scored) - caught
    out = {
        "measured": "2026-08-13, branch widen-sweep from workspace-rules at 398e954",
        "harness": "scripts/mutate.py — green control both sides, named failing "
                   "test required to credit a red, serial, one mutation at a time",
        "totals": {
            "planted": len(scored),
            "caught": caught,
            "survived": survived,
            "catch_rate": round(100.0 * caught / len(scored), 1) if scored else None,
            "survival_rate": round(100.0 * survived / len(scored), 1) if scored else None,
            "distinct_rows": len({r["row"] for r in scored}),
            "aborted_not_counted": len(records) - len(scored),
        },
        "by_area": {a: {"planted": n, "caught": c, "survived": n - c,
                        "survival_rate": round(100.0 * (n - c) / n, 1)}
                    for a, (n, c) in sorted(by_area.items())},
        "mutations": records,
    }
    dest = f"{W}/docs/evidence/mutation-sweep-widened-2026-08-13.json"
    json.dump(out, open(dest, "w"), indent=2)

    print(f"{'area':22} {'planted':>8} {'caught':>7} {'survived':>9} {'survival':>9}")
    print("-" * 60)
    for a, v in out["by_area"].items():
        print(f"{a:22} {v['planted']:8} {v['caught']:7} {v['survived']:9} "
              f"{v['survival_rate']:8.1f}%")
    print("-" * 60)
    t = out["totals"]
    print(f"{'TOTAL':22} {t['planted']:8} {t['caught']:7} {t['survived']:9} "
          f"{t['survival_rate']:8.1f}%")
    print(f"\ndistinct rows measured: {t['distinct_rows']}")
    print(f"aborted (measured nothing, not counted): {t['aborted_not_counted']}")
    print(f"\nwritten: {dest}")


if __name__ == "__main__":
    main()
