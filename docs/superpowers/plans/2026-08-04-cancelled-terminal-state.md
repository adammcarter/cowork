# Completing the terminal states — `cancelled` Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make `cancelled` — the sixth and last ADR 018 terminal state — reachable and correct.

**Architecture:** A durable store whose transactions are the linearization point; an `actor Registry` as sole authority for endings; an `actor Guardian` per dispatch owning process identity through an explicit phase machine. Every terminal ending — cancel, timeout and shutdown alike — claims durably before anything is signalled.

**Tech Stack:** Swift 6.2 (strict concurrency), macOS 14, Swift Testing, `modelcontextprotocol/swift-sdk` 0.12.1, Dispatch, Darwin.

<!-- agent-setup:writing-plans-plan:v1 -->

**Execution default: superpowers:subagent-driven-development.** Inline execution requires a recorded shared-state reason in this plan.

## Revision history, and the lesson from it

- **v1** — eight milestones. Fifteen findings, ten High.
- **v2** — nine milestones. Twelve findings, nine High.
- **v3** — this. **Four milestones**, because the findings stopped being about mechanisms and became
  about the decomposition.

Round 3's advice, three separate times, was *merge*: M3 cannot compile because `Registry` arrives in
M5; M6 exposes concurrent launch before M7 makes the state truthful; timeout stays kill-before-claim
for three milestones after the race becomes reachable. Every slice created a window in which a
guarantee was broken and no test existed to notice.

**The conclusion, stated plainly: this change is atomic and pretending otherwise is what kept failing
review.** You cannot have a Guardian without a Registry, or a non-blocking dispatch without a shutdown
barrier, or a spawn window without a state that describes it. The two genuinely separable pieces — the
store, and the syscall seam — come first because everything depends on them. The rest is one cutover.

## Global Constraints

- **Verify with Xcode MCP only.** Never `swift build` / `swift test`.
- **~410 existing behavioural tests stay green at every commit.** A reddening test means a decision
  changed by accident — stop; do not adjust the test.
- **Every new test must DISCRIMINATE.** Before implementing, name the plausible wrong version that
  would still pass and close that hole. Rounds 2 and 3 found most proposed tests failed this bar,
  including a forced-pid-reuse test that passes against an implementation which never signals at all.
- **Never test file contents.** Suite names equal file names; test names short and verb-first.
- Test payloads conspicuous, never destructive; injection-shaped strings name
  `/tmp/cowork-must-not-exist` and assert it does not exist.
- Commits allowed, **no pushes**. Do not rebuild `.dogfood/cowork-pinned`.
- Containment is **never** `clean` — `unchecked` until ADR 022 clause 7 discovery exists.
- Knowingly **non-conformant with ADR 022 clause 2** (a dispatch does not survive client exit).

## Two decisions that are mine, not the reviewer's

Round 3 correctly refused to make these, because they are design choices rather than defects.

### `installedButNotFlushed` **authorises termination**

The record has been renamed into place. Any reader — `status`, `wait`, a later claim — will see
`cancelled` and act on it. So the worker must die: the visible state has to be true, and leaving a
live worker behind a readable ending is the exact untruth this whole design exists to prevent.

What is uncertain is only whether that ending survives a power cut, and the honest failure there is
benign: after a crash the record reads as never-having-happened *and* the worker is also gone, which
is consistent. The alternative — retain the claim, retry the flush, command afterwards — keeps a live
worker for as long as the retry takes while disk already says otherwise.

So `Claim.won(generation, durability:)` carries the uncertainty, `status` renders
`persistence: uncertain`, and the termination proceeds. ADR 018 clause 11 requires the distinction to
remain visible, and this makes it visible rather than making it decisive.

### `launching` needs an **epoch and a reconciliation rule**, or it is a new untruth

A durable `launching` record read by a *new* process means four incompatible things: nothing spawned,
a worker is still running, a worker finished, or the spawn failed. Adding the state without recovery
trades the spawn-window untruth for a restart untruth, and `wait` would block forever on work no one
owns.

So live records carry the **epoch** of the process that wrote them, and startup reconciles: any
non-terminal record from a previous epoch settles `failed` with an `owner-lost` diagnostic and
`containment: unchecked`. ADR 018 clause 1 already permits launch failure to end directly as `failed`.

**This requires amending ADR 018**, whose v1 machine is explicitly nine states. The amendment is
written before implementation, not filed as an audit note afterwards.

---

- [ ] **Milestone 1: The store, and everything that depends on how it commits**

**Closes:** round 2's F2, F3, F13, F15; round 3's F2, F3, F11, F12.

**Delivered behaviour:** A transaction API whose single result is the linearization point; a
three-valued durability; a generation; evidence settlement onto an already-terminal record; a
versioned schema with migration; and a compatibility adapter so the current synchronous `Dispatcher`
keeps compiling **and handles every durability case exhaustively**.

**Demo:** A record written by the *current* build is read by the new one and advanced. Then a
cancel-shaped sequence: settle `cancelled` with no output, settle evidence afterwards, reopen from
disk, and show the ending, the transcript, `sawEOF` and `containment` all survived.

**The transaction mechanism, specified rather than implied.** Round 3's sharpest correctness point:
a store *actor* with an `await` inside its transaction is re-entrant exactly like the Registry was.

```swift
protocol DispatchRecordStore: Sendable {
    /// Enqueues ONE synchronous, non-suspending read-validate-write-fsync closure
    /// on a private serial queue. There is no `await` inside it, so this result
    /// IS the linearization point — which an actor plus a suspension is not.
    func transact<T: Sendable>(_ body: @Sendable @escaping (inout Transaction) throws -> T) async throws -> T
}
```

The caller awaits; the closure does not suspend. Two claims cannot both read the same generation
because the second closure does not begin until the first has committed or failed.

**Migration is not optional.** `Stored` gains `generation`, `containment`, `sawEOF` and a `version`.
Synthesised `Codable` with three new non-optional fields makes every existing record fail to decode
and report `cannotRead` — every pre-upgrade dispatch becomes unreadable. Absent EOF decodes to
`unknown`, **not** `false`: we did not observe it, and saying we did is the same class of lie as the
rest of this work.

**Discriminating tests, per round 3's F11:**
- a **stale** generation is refused and the bytes on disk are unchanged;
- two evidence writers at the same generation cannot both commit;
- the verdict's state, diagnostics *and* strength are unchanged by evidence settlement;
- `sawEOF` round-trips true, false **and** unknown;
- the returned `Durability` is asserted, not discarded;
- every durability test **reopens the store** rather than reading through the same instance;
- fault injection at every write, rename and directory-fsync boundary — for `write`, `start`,
  `settle` *and* `settleEvidence`;
- a real fixture record written by the current build.

**The adapter, per round 3's F2.** `Dispatcher` keeps its synchronous shape this milestone, and gains
an exhaustive `switch` over `Durability` — `.notCommitted` on `write` refuses the dispatch,
`.notCommitted` on `start` refuses before the worker gets the task, `.notCommitted` on `settle` is a
fault. Production-path tests for each. The claim that only `Registry` mutates is **not** made here;
`Registry` does not exist yet, and asserting it would be false.

---

- [ ] **Milestone 2: The seams, tested as contracts only**

**Closes:** round 2's F9; round 3's F8.

**Delivered behaviour:** `ProcessControl` over spawn / status-without-reaping / signal / verify / reap,
**and** `ProcessEventSource` over exit and read notification — because round 3 was right that
`ProcessControl` alone cannot delay a source callback, so the claim that the fake could was
unsupported.

**Demo:** The recording fake's own contract — call ordering is captured, reuse can be forced, a
notification can be withheld and released.

**What this milestone does NOT do.** It does not test the pid-reuse defence. There is no `Guardian`
yet, so such a test could not prove production uses the seam — and its only assertion would be
negative, passing against an implementation that never signals at all. That test lives in M3, against
a real guardian, asserting the **positive** sequence: spawned with this pid · status observed without
reaping · the intended group signalled · verified gone · reaped exactly once · reuse activated · a
late termination request produced **no further signal**.

---

- [ ] **Milestone 3: The cutover**

**Closes:** round 2's F1, F4, F5, F6, F7, F10, F11, F12; round 3's F1, F4, F5, F6, F7, F9, F10.

**Delivered behaviour, in one commit because every attempt to split it created a window:**

| | |
|---|---|
| `actor Guardian` | phase machine; exclusive identity, signalling, verification, exactly one reap; a **pre-spawn terminal phase** so a claim that wins before the spawn prevents it |
| `actor Registry` | sole authority; claim outcomes; `authorizeLaunch` / `registerSpawn` with **exhaustive persistence branches**; `LiveSlot` reserved before the start gate; `wait` registered inside the reading turn |
| `launching` | durable, epoch-stamped, with startup reconciliation |
| `Dispatcher` | async; returns an identifier immediately |
| `main.swift` | async handlers; `+cancel`, `+wait`; two-phase shutdown barrier |
| cancel | claim → only `.won` commands → the signal-exit loses |
| **timeout** | **the same protocol, in this same commit** |
| lifetime | top-level guardian catch, completion monitor, unregistration |

**Why timeout is here and not later.** The race becomes reachable the moment concurrent claimants
exist — which is this commit. Shipping the cutover with the guardian still independently killing on a
deadline means a ceiling can signal, the exit can reach the registry first, and the record commits
`failed` for work the ceiling stopped.

**Why `Spawner` deletion is here.** It cannot be deleted before `Registry` exists and cannot survive
after `Dispatcher` goes async. It is one atomic edit.

**A lifecycle transaction, once submitted, is uncancellable from the caller's side** (round 3's F10):
cancelling the MCP handler task must not let a committed `cancelled` skip its termination command. The
winning claim's side effect is scheduled from registry-owned work, never from the request task.

---

- [ ] **Milestone 4: The races, proven**

**Closes:** every remaining test-quality finding.

Deterministic barriers and the M2 fakes, not `async let` and hope:

| Test | Defends |
|---|---|
| forced pid reuse between exit-observation and reap → no signal after reap, full positive sequence | pid-reuse defence |
| `terminate()` suspended in grace while `run()` resumes → exactly one reap, no signal after it | guardian re-entrancy |
| two claims at one barrier inside the store transaction → exactly one `won` | claim atomicity |
| directory-fsync failure after rename → `won(durability: .uncertain)`, termination **does** run, `status` says `persistence: uncertain` | the decision above |
| cancel between `posix_spawn` returning and registration → contained before any further I/O | spawn window |
| cancel while `launching` → the spawn never happens | pre-spawn terminal phase |
| crash with a `launching` record, restart → reconciled `failed` / `owner-lost`, `wait` returns | epoch recovery |
| worker exits one microsecond inside its ceiling, exit notice withheld → `succeeded` | deadline linearisation |
| worker exits *after* its ceiling, exit notice delivered first → `timed_out` | the reverse, which v1 never tested |
| grandchild keeps writing after the leader exits → settles promptly, tail present, `sawEOF: false` | bounded drain |
| descriptor reused by a second dispatch after a source is cancelled → no cross-talk | source lifetime |
| clean client EOF with a live dispatch → claimed, contained, settled before exit | shutdown |
| a valid backend whose resolved executable does not exist → `failed`, never stranded | guardian catch |
| MCP handler cancelled between store commit and guardian command → command still happens exactly once | transaction cancellation |

---

## Self-review

**Coverage.** Every finding from all three rounds maps to M1, M2, M3 or M4.

**The honest cost.** M3 is large, and that is the point rather than an oversight — three rounds of
review said the seams between smaller milestones were where the untruths lived. It is testable
throughout because M1 and M2 give it a store and a fake to build against.

**Open before M3 begins:** ADR 018 must be amended for `launching` and the epoch, and the design
document must be updated to carry the store-transaction linearization point rather than the
actor-held claim it currently describes.
