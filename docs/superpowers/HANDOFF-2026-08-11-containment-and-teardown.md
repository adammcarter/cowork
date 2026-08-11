# Containment, then teardown — overnight handoff

**Where it stopped: SIGN-OFF, waiting for you.** Two features, built in order,
the second gated on the first being reviewed green. Nothing is pushed, nothing
is merged. Branch `containment`, worktree
`/Users/adamcarter/repos/cowork-v2-containment`.

```
  CONTAINMENT   ✓ frame  ✓ spike  ✓ risk  ✓ architect  ✓ red  ✓ green
                ✓ review PASS   ✓ demo
  TEARDOWN      ✓ architect  ✓ risk  ✓ red  ✓ green  ✓ review PASS
                ✓ gap round  ✓ demo
                                              ⏸ SIGN-OFF ← you
                                                LAND (yours, not mine)
```

## Read this first

**A defect the whole suite missed, found by driving the real binary.**
`standardizedFileURL` strips a leading `/private` on Darwin, and only once the
path exists — which is true at reclaim and false at the `init` that recorded the
root's spelling. So a records root handed over in canonical form
(`/private/var/folders/…`) made the reclaim's first gate permanently unequal:
**every reclaim refused and leaked its directory**, while the caller's hook still
exited 0 and the teardown read as done from outside. Fixed in `052bc3d` — both
operands now go through one canonicalisation, which also covers any records root
reached through a symlink. The guard was kept, not removed; the outside-the-root
refusal still fires, and deleting the guard turns that test red.

Nothing in 640 unit tests or 716 journeys caught it. The demo did, on the first
card that used a canonical temp path.

## What it does now

**Containment.** Every CLI ending is surveyed. Cowork searches for survivors by
the union of an exec-time environment mark (`COWORK_DISPATCH_ID`), a
`(pid, start_time)` ledger recorded at spawn, and process-group membership; it
identity-checks before signalling anything; and it settles `clean` or `fault`.
Before this, every dispatch ended `containment: unchecked`. A task the worker
never took is also no longer a success — three-valued delivery, diagnostic
`task.delivery=fault`.

**Teardown.** A dispatch may declare a `teardown` object — `command` (argv, never
a shell, never authored by cowork) and optional `on` (which endings it runs on;
default `succeeded`, widen-only). After the dispatch settles, the caller's hook
runs and then the directory is reclaimed through the already-shipped
quarantine → verify → condemn → delete protocol. It is **opt-in**: no
declaration means the directory is kept and stays follow-up-able. Gates:
provisioned, ending in the recorded set, containment `clean`, evidence
committed. A non-zero hook is recorded, never obeyed, and never changes the
worker's outcome.

## Numbers, all measured by me

| | Before | After |
|---|---|---|
| Unit tests | 549 / 67 suites | **640 / 75 suites** |
| Deliberate failures | 9 | **7** |
| Journeys | 710 / 195 | **716 / 196, green** |

The 9 → 7 is exactly the two `GuardianRunTests` placeholders this feature
existed to fill (6 Dispatcher + 1 Verdict remain, untouched). Six existing tests
that pinned the "no `clean` can ever be earned" world moved deliberately, each
enumerated in the build plan before the build started.

**Known flake:** three `GuardianRunTests` deadline tests and
`TheGrammarIsAnOrderedPipelineJourney` can fail under full parallel load and
pass in isolation every time (measured across six full runs). They were not
loosened to produce a clean number.

## The demo — 13 cards, all run by me on the real binary

Pack: `docs/superpowers/demo/2026-08-11-containment-teardown/`. Run `stage.py`,
then `reset.sh`, then drive each scenario. It defaults its own paths; no editing.

| Card | Claim |
|---|---|
| C1 | a dispatch settles `containment: clean` |
| C2 | a helper that `setsid()`'d out of the group is found by its mark and killed |
| C3 | one dispatch's survey does not touch its neighbour's worker |
| C4 | a 70KB task the worker never read ends `failed`, `task.delivery=fault` |
| C5 | SIGKILL cowork → the worker orphans to `ppid=1`; record says `unchecked` |
| T1 | declared teardown: hook runs, directory gone |
| T2 | undeclared: directory kept, follow-up reuses it |
| T3a/b | same failing worker — default keeps, widened `on` tears down |
| T4 | hook exits 7: recorded with diagnostics, reclaim proceeds, worker still `succeeded` |
| T5 | containment `unchecked` holds the directory, and names why |
| T6 | five malformed declarations refused by name, nothing created |
| T7 | a substitute swapped in at the provisioned name **survives untouched** |

C2 and T7 are the two worth watching. C5 is the honest one.

## What is NOT done, stated rather than discovered

- **A SIGKILLed cowork still orphans workers.** ADR 022 clauses 3–5 and 13 — the
  out-of-process guardian, the death pipe, station replay — are **not built**.
  Card C5 demonstrates the orphan live. Only clauses 6–12 are confirmed.
- **`clean` is narrow.** It means the three mechanisms ran and found no verified
  survivor under a same-UID search. It is never proof of idleness, and a helper
  that scrubs its own environment in place can still hide.
- **A settled containment `fault` cannot be staged with real processes** — SIGKILL
  cannot be dodged and zombies reap in milliseconds (measured in the spike). Its
  evidence is seam-injected tests, cited as such rather than dressed up as a demo.
- **No crash resume for teardown.** A follow-up may legitimately occupy the
  directory after a restart, so a decided-but-unrun teardown says so and nothing
  runs.
- **Old-build skew leaks, never wrong-deletes.** A build predating these fields
  rewriting a record drops them; the directory survives. Accepted, stated.
- `task.delivery=undetermined` is pinned but rare; a task under the 64KiB pipe
  buffer that the worker never reads settles `complete`, because the bytes left
  cowork's hands. That limit is stated in the row, not assumed.

## Two calls I made that you may want to reverse

1. **Teardown is opt-in by declaration** (ADR 027 clause 3). I first ruled it
   default-on from the ADR's Confirmation section, then reversed: default-on had
   no opt-out, so every provisioned success would be auto-deleted and
   permanently non-follow-up-able, putting ADR 027 in conflict with ADR 014
   clause 9. Retrofitting default-on later is a gate-condition change only.
2. **The five teardown rows are `VERIFIED_LOCAL` by unit suites.** Their
   `live_demo` requirement is met by the demo *you* run, not by anything already
   recorded. I did not relabel a unit suite as a journey to make a policy line
   go green.

## If you want to land it

`/merge` from the worktree. I did not push, did not merge, and did not run it —
that gate is yours.
