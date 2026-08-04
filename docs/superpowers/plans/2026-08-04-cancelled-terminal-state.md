# Completing the terminal states — `cancelled` Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make `cancelled` — the sixth and last ADR 018 terminal state — reachable and correct.

**Architecture:** A durable store whose transactions are globally serialised **across processes**; a per-process ownership lease so a record has exactly one authority; an `actor Registry` as that authority; an `actor Guardian` per dispatch owning process identity through a phase machine. Every terminal ending — cancel, timeout, shutdown — claims durably before anything is signalled. The replacement is built and tested as a dark parallel path, then activated in one commit.

**Tech Stack:** Swift 6.2 (strict concurrency), macOS 14, Swift Testing, `modelcontextprotocol/swift-sdk` 0.12.1, Dispatch, Darwin.

<!-- agent-setup:writing-plans-plan:v1 -->

**Execution default: superpowers:subagent-driven-development.** Inline execution requires a recorded shared-state reason in this plan.

## Revision history

| | Shape | Result |
|---|---|---|
| v1 | 8 milestones | 15 findings, 10 High |
| v2 | 9 milestones | 12 findings, 9 High |
| v3 | 4 milestones ("it's atomic") | 9 findings, 8 High |
| **v4** | **5 milestones, dark path then activation** | this |

v3 concluded the change was atomic and put the whole cutover in one commit. Round 4 accepted the
*conclusion* about activation but rejected the *execution*: **"the necessary atomicity is in
activation, not in placing every implementation file and every test into one enormous commit."** So
the replacement is now built dark — fully implemented and fully raced against the fakes — while the
old path stays wired to production, and one final commit switches the routing.

Round 4 also found the thing every earlier round had walked past.

## The defect that is already shipped

Several cowork processes run over one record root — that is the stdio topology, and it is ADR 029's
own motivating measurement. `FileSystemDispatchRecords` serialises with an **`NSLock`**, which is
instance-local. Two servers can read the same generation, both install the next, and **both be told
they won**. Atomic rename prevents a torn file; it does not prevent two successful claims.

This is not a defect in the plan. It is in the build today, and ADR 018 clause 5's exactly-one-ending
rule does not currently hold across processes. Milestone 1 fixes it whether or not `cancelled` is ever
built.

## Global Constraints

- **Verify with Xcode MCP only.** Never `swift build` / `swift test`.
- **~410 existing behavioural tests stay green at every commit.** A reddening test means a decision
  changed by accident — stop; do not adjust the test.
- **Every new test must DISCRIMINATE.** Name the plausible wrong version that would still pass, and
  close that hole. Three rounds found tests that passed against the bug they were written to catch —
  including a pid-reuse test that passes against an implementation which never signals at all.
- **Cross-process tests use two real OS processes.** Two tasks against one store instance prove
  nothing about the failure being fixed.
- Never test file contents. Suite names equal file names; test names short and verb-first.
- Payloads conspicuous, never destructive; injection-shaped strings name `/tmp/cowork-must-not-exist`.
- Commits allowed, **no pushes**. Do not rebuild `.dogfood/cowork-pinned`.
- Containment is never `clean`; `pending` until the guardian acknowledges, then `unchecked`.
- Knowingly **non-conformant with ADR 022 clause 2** (a dispatch does not survive client exit).

## Decisions, corrected

**`installedButNotFlushed` authorises termination — but as a trade, not a dominant choice, and the
uncertainty must be persisted.** My earlier reasoning was wrong: after a directory-flush failure the
conservative restart outcome is the **previous** record, so the worker is dead while disk says
`running` — not the tidy "never happened" I claimed. Terminating still wins for the common case (an
ordinary crash after the rename, where the ending is visible and must be true), but `Stored` carries
a `persistence` field so a **fresh or foreign reader** can see the uncertainty, and containment is
`pending` between the claim and the guardian's acknowledgement.

**Owner loss ends `cancelled`, not `failed`.** ADR 018 clause 9 assigns station loss to cancellation.
`failed` describes a worker or launch outcome; owner loss is an orchestrator event, and in `launching`
cowork does not even know whether the spawn happened. Recovery preserves that uncertainty.

**The launch contract is the honest weaker one.** Actor isolation does not order a resumed launch
continuation behind a termination message sent afterwards, so "cancellation while `launching` means
the spawn never happens" is unachievable without a pre-exec gate. What holds: cancellation *before*
`authorizeLaunch` commits prevents the spawn; after it, spawn may race and registration must contain
before any further parent-side I/O. The stronger guarantee needs a bootstrap child and is out of scope.

---

- [ ] **Milestone 1: One writer at a time, across processes**

**Closes:** round 4 F1, F6, F7; round 3 F2, F3, F11, F12; round 2 F2, F3, F15.

**Delivered:** a cross-process advisory lock per dispatch, held across the whole
read-check-write-rename-fsync; a transaction whose result is the linearization point; three-valued
durability **persisted** so any reader sees it; generation; evidence settlement; versioned schema with
migration; and a compatibility adapter with **per-operation** uncertainty policy.

**Demo:** Two real `cowork` processes claim the same running dispatch simultaneously. Exactly one
wins; the other is told which ending stood. Today that demo produces two winners.

```swift
protocol DispatchRecordStore: Sendable {
    /// ONE synchronous, non-suspending closure, run while holding an exclusive
    /// advisory lock on this dispatch's own lock file. The lock is what makes it
    /// global — a serial queue only serialises its own instance, and several
    /// cowork processes share this root.
    func transact<T: Sendable>(_ id: DispatchID,
                               _ body: @Sendable @escaping (inout Transaction) throws -> T)
        async throws -> T
}
```

`Transaction` exposes only value types, so a closure cannot smuggle mutable state into a task and
mutate it after returning. A body that re-enters the same queue hits a `dispatchPrecondition` and
fails immediately rather than deadlocking.

**Per-operation uncertainty policy** (round 4 F7 — decision (a) covered only terminal claims):

| Operation | On `installedButNotFlushed` |
|---|---|
| `write` | retry the flush; if still uncertain, return the id **with** an uncertain-persistence result — never a plain refusal for a dispatch now visible on disk |
| `start` / `launching` | **do not spawn.** No task has been delivered yet, so retry or durably restore the prior state |
| terminal `settle` | proceed and command termination — the ending is visible and must be true |

**Discriminating tests:** stale generation refused with bytes unchanged · two evidence writers at one
generation, one commits · verdict state, diagnostics *and* strength unchanged by evidence · `sawEOF`
round-trips true/false/**unknown** · durability asserted, never discarded · every durability test
**reopens the store** · fault injection at every write/rename/dir-fsync boundary for all four
operations · a real fixture written by the current build · **two OS processes racing one claim**.

---

- [ ] **Milestone 2: The seams**

**Closes:** round 2 F9, round 3 F8.

`ProcessControl` (spawn · status-without-reaping · signal · verify · reap) and `ProcessEventSource`
(exit and read notification delivery), with recording fakes. **Contract tests only** — there is no
Guardian yet, so a defence test here could only assert a negative and would pass against an
implementation that never signals at all.

---

- [ ] **Milestone 3: A record has exactly one owner**

**Closes:** round 4 F2, F8.

**Delivered:** a process-lifetime ownership lease — a unique epoch file with an exclusive advisory
lock, acquired before any live record is written and held until exit; the epoch stamped on every live
record; `ownedElsewhere` refusals; and startup reconciliation that may only touch an epoch whose lock
it has **successfully acquired**, proving no live owner remains.

**Demo:** Process A runs a long dispatch. Process B starts, sees A's live record, and **leaves it
alone** — `status` reads it, `cancel` refuses `ownedElsewhere`. Kill A; B acquires the lease and
reconciles the record as `cancelled` with owner-loss provenance and `containment: unchecked`.

**Why an epoch alone was not enough.** It names a writer; it does not prove that writer is dead. My
v3 rule would have settled another live server's running dispatches as `failed`, and let a foreign
process win a `cancel` it held no guardian to carry out.

Tools are not served until reconciliation completes.

---

- [ ] **Milestone 4: The replacement, built dark**

**Closes:** round 2 F1, F4–F7, F10–F12; round 3 F1, F4–F7, F9, F10; round 4 F3, F4, F5, F9.

`actor Registry`, `actor Guardian`, the `launching` state, the launch handshake, `LiveSlot`, `wait`,
two-phase shutdown, cancel **and timeout** — fully implemented and fully raced against the M2 fakes,
and **not wired to production**. The old synchronous `Dispatcher` still serves every call.

This is where all the danger lives, so this is where every race test lives — proven *before* the code
is reachable rather than a milestone later.

- **Provisional slot before the first `await`** (F4), and shutdown counts in-flight admissions.
- **`wait` resumes on settlement**, not on the claim (F9) — otherwise it returns `cancelled` with no
  transcript and the record then materially changes.
- **Lifecycle transactions are uncancellable from the caller's side** — a cancelled MCP handler must
  not let a committed `cancelled` skip its termination.
- **Timeout has cancel's protocol here**, not later.

Race tests: forced pid reuse with the full positive sequence · `terminate()` suspended in grace while
`run()` resumes → exactly one reap, no signal after it · two claims at one barrier → one `won` ·
dir-fsync failure → `won(uncertain)`, termination runs, a **foreign reader** sees the uncertainty ·
cancel between spawn and registration → contained before further I/O · cancel before `authorizeLaunch`
commits → no spawn (**the honest contract**) · admission racing shutdown · worker exiting either side
of its ceiling with the notice withheld · grandchild holding stdout · descriptor reuse · handler
cancelled between commit and command.

---

- [ ] **Milestone 5: Activation**

One commit: `Dispatcher` async, `main.swift` async with `+cancel` `+wait` and the shutdown barrier,
`Spawner` and `ProcessSpawner` deleted, routing switched to the registry.

Nothing new is written here. Everything being switched on was proven in M4.

**Demo:** through the built binary — dispatch a 60-second worker, `cancel` it, `status` shows
`cancelled` with `containment: unchecked`, `pgrep` finds no survivor, and the partial transcript is
present.

---

## Before M4 begins

- **Amend ADR 018** for `launching`, the ownership lease and epoch, and owner loss ending `cancelled`.
- **Update the design document** to carry the store-transaction linearization point and the
  cross-process lock, rather than the actor-held claim it still describes.

## Self-review

**Coverage.** Every finding from four rounds maps to M1–M5.

**What changed and why it is better.** v3 said "atomic" and meant one commit; round 4 showed the
atomicity belongs to *activation*. Building dark means M4 — the milestone containing every race — is
fully tested while unreachable, and M5 is a routing change with no new logic. That is a smaller
irreversible step than v3 proposed and a far smaller one than v1's nine.
