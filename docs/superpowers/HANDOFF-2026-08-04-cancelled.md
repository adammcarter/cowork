# Handoff — `cancelled`, and the terminal state set

Branch `milestone-1-skeleton`, worktree `cowork-v2-milestone-1-skeleton`. Written
2026-08-04, at the end of the overnight run. Plan:
`docs/superpowers/plans/2026-08-04-cancelled-terminal-state.md`.

**Read this before the plan.** The plan says what was intended; this says what
is true.

---

## Where it stands

**485 tests, 470 passing, 15 failing.** The 15 are `unimplemented()`
placeholders — named behaviours with no test yet, deliberately red — and that
count has not moved through twelve commits, two store rewrites, a new lifecycle
state and a complete parallel execution path. It is the invariant that caught
the one real regression, so keep it: **any change in the failure count means a
decision changed by accident.**

Verify with Xcode MCP `RunAllTests` on scheme `cowork`, not the command line.

## What now works, proven through the real binary

Both demos ran against `.build/release/cowork` over stdio JSON-RPC. The pinned
`.dogfood/cowork-pinned` was deliberately NOT rebuilt.

| Behaviour | Evidence |
|---|---|
| Four tools served | `['cancel', 'dispatch', 'status', 'wait']` |
| Dispatch returns immediately | two dispatches accepted in 0.03s while a 30s worker ran |
| `cancel` | `state: cancelled`, `cancelled.requested`, partial transcript `starting the long job` present |
| No orphan | both worker pids gone after the cancel |
| `needs_input` | `verdict: needs_input (declared)`, carrying `question=which one?` |
| Clean drain on EOF | server exit 0, no workers left, record `cancelled` / `cancelled.shutdown` / `sawEOF: yes` / `settlement: complete` |

## The two bugs found after activation, and why they matter more than the fixes

**Worker declarations went dark.** Activation severed the wire between the
declaration channel and the verdict: the guardian handed every child a
`COWORK_DECLARE_PATH` and nobody read it back, so `needs_input` and `blocked`
became unreachable end to end. **No test reddened.** `WorkerDeclarationTests`
proves the channel alone and `VerdictTests` proves the rule alone, and neither
runs a worker — a unit test cannot see a wire that is not there. Fixed in
`880f30d`; `DeclaredEndingTests` now runs real workers that exit ZERO, so an
implementation ignoring the channel reports `succeeded` and the suite says so.

**A worker existed and the registry could not see one.** Between authorising a
launch and being handed the guardian, `shutdown` walked straight past live
dispatches — cowork exited reporting a clean drain with its worker still
running — and `cancel` released the live slot, so the registration that followed
reported the caller's own cancellation back to them as a *spawn fault*, killed
the worker itself, and threw the containment and transcript away.
`LaunchHandshakeTests` passed throughout because it calls the low-level `claim`,
which does not release the slot. Fixed in `7e899c8` under one invariant: **the
registry holds the guardian for as long as a worker exists, and the registry
alone performs containment.**

Both were found by writing an end-to-end test *after* a subagent flagged a
suspicion in its own report. The lesson is the same twice: **components that are
each individually proven can be wired to nothing at all.**

## Knowingly not done

- **ADR 022 clause 2 non-conformance.** A dispatch does not survive its client
  exiting. Clean EOF drains every worker on purpose; there is no detach.
- **A SIGKILLed cowork still orphans.** Nothing survives to reap. `Ownership`
  reconciles the *records* on the next start (owner loss ends `cancelled` with
  `owner-lost`), but the processes are already gone from cowork's reach.
- **`containment` is never `clean`.** The vocabulary is `pending | unchecked |
  fault` because nothing in this build performs the verification, and a clean
  containment nobody verified is what ADR 001 clause 7 forbids. `fault` can now
  reach a record where before it was discarded — that was half the point of the
  second fix. **`sawEOF` is the field that discriminates "cowork watched this
  worker" from "nobody looked"**, not `containment`. A first draft of
  `LaunchWindowTests` got this wrong; the correction is recorded in the test.
- ~~The deadline supervision task leaks.~~ **Fixed in `56519a6`.** The registry
  now owns the supervisor and drops it where it drops the live slot and the
  guardian; `Registry.isSupervising` is the fact no record can answer.
- **Acceptance evidence does not exist yet, and the reason is deliberate.**
  `uc matrix validate` is `ok: true` and `uc scan` exits 0 across **68 rows,
  0 invalid, 18 bound** — but `verified_local` is **0 and cannot rise**.
  `use-cases/verifiers/run.sh` is an intentional always-fail stub: it exits 1
  for every slug, so no row can pass merely by existing. Every one of the 18
  bound rows therefore reads `STALE_LOCAL` with a recorded FAILING
  verification, left in the ledger rather than tidied away.

  > An earlier draft of this handoff said `.use-cases/verifiers/` "does not
  > exist at all". That was wrong — the verifier is present and is a stub. The
  > net effect is the same, but the fix is different: **replace a placeholder**
  > with a harness that drives a real journey against `.build/release/cowork`,
  > rather than build a directory from nothing.

  Until that lands, "acceptance" is a word with nothing behind it, and no row
  in this repo may leave `planned` — which is the repo's own stated rule, not
  an oversight.
- **`status` throws away the containment it is handed.** `Status.of`
  (`Sources/CoworkKit/Status.swift:123`) hardcodes `containment: .unchecked`
  and never reads `record.containment` — so the `fault` that `7e899c8` made
  reachable **is invisible to every caller**. A worker that may have survived
  reads identically to one nobody looked at, which is the exact confusion that
  fix existed to remove. The comment beside it ("nothing in this rewrite
  performs either check yet") was true before the guardian started recording
  reap failures and is now stale. `DispatchStatus.OutputSettlement` has the
  same shape of bug: it is derived from `record.output == nil` and ignores
  `record.settlement` entirely, so a `persistence_fault` renders as an
  ordinary `pending`. Both types carry a `.fault` case nothing can produce.
  **This is the first thing to fix** — it is the tail of last night's work, not
  a new feature.
- **`Registry.handedOver` and `Guardian.preventLaunch` are production-dead.**
  Reachable only from tests since activation. Vestigial rather than wrong, but
  `Guardian.supervise` was exactly this and became a second copy of a wire that
  then broke — so do not leave them indefinitely.

## What to check first

1. Run the suite. If it is not 485/470/15, find out what changed before doing
   anything else.
2. Fix `Status.of` — the containment fault reaches the record and dies there.
3. Replace the `journey` verifier stub with a harness that drives
   `.build/release/cowork`. Until it does, no row can leave `planned`.

## The shape, for whoever picks this up

```
dispatch ─→ Registry.admit ─→ authorizeLaunch ──→ Guardian.start (posix_spawn)
                                    │                     │
                          slot + token reserved      the whole remaining
                          record: launching          window: nothing reaped,
                                    │                nothing written
                                    ▼                     ▼
                              registry.attach ◄───────────┘   ← the invariant:
                                    │                            the registry can
                                    ▼                            now command it
                            registerSpawn(token)
                          ┌─────────┴──────────┐
                     .continue          .terminateBecause
                          │                    │
              supervise + observe    carryOutStandingEnding
                          │                    │
                          └────────┬───────────┘
                                   ▼
                          claim  ──→  carryOut  ──→  settleEvidence
                       (never suspends)  (kill, reap,      (once, and the
                        one ending        harvest)          record's own
                        per dispatch)                       settlement says so)
```
