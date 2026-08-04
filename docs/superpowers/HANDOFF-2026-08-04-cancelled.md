# Handoff — `cancelled`, and the terminal state set

Branch `milestone-1-skeleton`, worktree `cowork-v2-milestone-1-skeleton`. Written
2026-08-04, at the end of the overnight run. Plan:
`docs/superpowers/plans/2026-08-04-cancelled-terminal-state.md`.

**Read this before the plan.** The plan says what was intended; this says what
is true.

---

## Where it stands

**483 tests, 468 passing, 15 failing.** The 15 are `unimplemented()`
placeholders — named behaviours with no test yet, deliberately red — and that
count has not moved through eleven commits, two store rewrites, a new lifecycle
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
- **The deadline supervision task leaks.** `Task { await
  registry.superviseDeadline(of: id) }` sleeps the whole ceiling — 3600s by
  default — and is never cancelled when a worker finishes early. It re-checks
  and loses the claim, so the *answer* is right, but a long-lived server
  accumulates one sleeping task per dispatch for an hour. **Fix this first.**
- **Acceptance evidence does not exist yet.** `uc matrix validate` is `ok:
  true`, but every row requires a `journey` verifier and `.use-cases/verifiers/`
  does not exist at all — 0 of 58 behaviours verified, which is this greenfield
  repo's stated design ("every row is `planned` until a performed journey
  against the built executable verifies it"). Two rows were bound to the tests
  written tonight
  (`dispatch.lifecycle.a_worker_says_why_it_stopped_early` →
  `DeclaredEndingTests`,
  `dispatch.containment.a_worker_does_not_outlive_the_dispatch_or_reach_past_its_own_handles`
  → `LaunchWindowTests`); their `uc verify` runs are recorded as FAILING,
  because the harness they require has not been built. That failure is honest
  and was left in the ledger rather than cleaned up.
- **`Registry.handedOver` and `Guardian.preventLaunch` are production-dead.**
  Reachable only from tests since activation. Vestigial rather than wrong, but
  `Guardian.supervise` was exactly this and became a second copy of a wire that
  then broke — so do not leave them indefinitely.

## What to check first

1. Run the suite. If it is not 483/468/15, find out what changed before doing
   anything else.
2. Fix the supervision-task leak — it is small, it is real, and it is in code
   that was just rewritten.
3. Build the `journey` verifier harness. Until it exists, no row in this repo
   can be anything but `planned`, and "acceptance" is a word with nothing
   behind it.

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
