# Completing the terminal states — `cancelled` Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make `cancelled` — the sixth and last ADR 018 terminal state — reachable and correct.

**Architecture:** An `actor Registry` is the sole authority for records and terminal claims. An `actor Guardian`, one per dispatch, exclusively owns a worker's process identity through an explicit phase machine, and holds one `Task` that waits on kqueue events rather than blocking. Every terminal ending — cancel *and* timeout — claims durably before anything is signalled.

**Tech Stack:** Swift 6.2 (strict concurrency), macOS 14, Swift Testing, `modelcontextprotocol/swift-sdk` 0.12.1, Dispatch, Darwin.

<!-- agent-setup:writing-plans-plan:v1 -->

**Execution default: superpowers:subagent-driven-development.** Inline execution requires a recorded shared-state reason in this plan.

**Revision history.** v1 was reviewed adversarially and returned fifteen findings, ten High
(`docs/superpowers/reviews/2026-08-04-plan-adversarial-round2.md`). This is a restructure, not a
patch: the durable store must change *before* anything else, and a fake process layer must exist
*before* any race test can discriminate a right implementation from a wrong one. Each milestone names
the findings it closes.

## Global Constraints

- **Verify with Xcode MCP only.** Never `swift build` / `swift test`.
- **~410 existing behavioural tests stay green at every commit.** A reddening test means a decision
  changed by accident — stop, do not adjust the test.
- **TDD, red first, per behaviour**, and every new test must **discriminate**: before writing the
  implementation, ask what plausible wrong version would still pass, and close that hole. Round 2
  found most v1 tests failed this bar.
- **Never test file contents.** No test asserts on source text.
- Suite names equal file names; test names short and verb-first.
- Test payloads conspicuous, never destructive; injection-shaped strings name
  `/tmp/cowork-must-not-exist` and assert it does not exist.
- Commits allowed, **no pushes**. Do not rebuild `.dogfood/cowork-pinned`.
- Containment is **never** `clean` — `unchecked` until ADR 022 clause 7 discovery exists.
- Knowingly **non-conformant with ADR 022 clause 2** (a dispatch does not survive client exit).

## The two things v1 got structurally wrong

1. **It treated the store as untouched.** It is not. A cancelled record must still receive its final
   transcript, its EOF state and its containment result — and today `settle` refuses everything once
   terminal, while `Stored` has nowhere to put them. That is milestone one, not a footnote.
2. **It expected races to be tested by hope.** `async let`, a sleep, and a comment do not force an
   interleaving. Every race in this design needs an injectable seam and a deterministic barrier, or
   the test passes against the bug it was written to catch.

---

- [ ] **Milestone 1: The store can say three things it currently cannot**

**Closes:** F2 (terminal records cannot receive evidence), F3 (post-rename fsync ambiguity), F13
(sole-committer not enforced), F15 (illegal transitions reported as a lost race).

**Delivered behaviour:** `DispatchRecords` gains a generation, a three-valued durability result, and a
separate evidence-settlement transaction that updates output, EOF and containment on an
already-terminal record **without** touching the verdict that won. The mutating surface is split from
the read-only one.

**Demo:** Cancel-shaped sequence at the store level — settle `cancelled` with no output, then settle
evidence, then reopen the store from disk and show the terminal state, the transcript, the EOF state
and `containment: unchecked` all survived a restart.

**Why first.** Every later milestone commits endings through this. Building the registry on a store
that silently discards a cancelled worker's answer would mean discovering it at M8 and unwinding four
milestones.

**Files:**
- Modify: `Sources/CoworkKit/DispatchRecords.swift`, `Sources/CoworkKit/FileSystemDispatchRecords.swift`, `Sources/CoworkKit/DispatchRecord.swift`, `Sources/CoworkKit/InMemoryDispatchRecords.swift`
- Test: `Tests/CoworkKitTests/RecordEvidenceTests.swift` (new)

**Interfaces produced:**
```swift
struct Generation: Equatable, Sendable { let value: UInt64 }

enum Durability: Equatable, Sendable {
    case committed(Generation)
    /// Renamed into place, but the directory flush failed. The record IS
    /// visible; whether it survives a power cut is unknown. Not a success and
    /// NOT a plain failure — a caller that treats it as either will either kill
    /// on an ending nobody can read back, or leave a visible ending unacted on.
    case installedButNotFlushed(Generation, because: String)
    case notCommitted(String)
}

enum Containment: String, Codable, Sendable { case unchecked, pending, fault }

protocol DispatchRecordsReading: Sendable {          // status, wait, reporting
    func record(_ id: DispatchID) throws -> DispatchRecord?
}
protocol DispatchRecords: DispatchRecordsReading {   // constructed and retained ONLY by Registry
    func write(_ record: DispatchRecord) throws -> Durability
    func start(_ id: DispatchID) throws -> Durability
    func settle(_ id: DispatchID, as verdict: Verdict, with output: RetainedOutput?) throws -> Durability
    /// Terminal verdict untouched; only settlement fields move. Generation-checked
    /// so a stale snapshot cannot overwrite a newer one.
    func settleEvidence(_ id: DispatchID, expecting: Generation,
                        output: RetainedOutput?, containment: Containment,
                        sawEOF: Bool) throws -> Durability
}
```

- [ ] **Step 1: Write the failing test — a cancelled record keeps what the worker managed to say**

```swift
@testable import CoworkKit
import Foundation
import Testing

/// A cancelled worker had usually said something before it was stopped. Today
/// that is unreachable: the ending commits with no output, `settle` refuses
/// every later update, and the transcript arrives afterwards.
@Suite
struct RecordEvidenceTests {

    @Test func `a cancelled record still receives the answer it had started`() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("evidence-\(UUID().uuidString)")
        let store = try FileSystemDispatchRecords(root: root)
        let id = DispatchID(value: "d_EVIDENCE")
        _ = try store.write(DispatchRecord(id: id, backend: "b", task: "t", workspace: nil))
        _ = try store.start(id)

        // Cancel commits first, with nothing retained — the guardian is still
        // draining at this moment.
        let ending = try store.settle(id, as: Verdict(state: .cancelled, strength: .exitCodeOnly),
                                      with: nil)
        guard case let .committed(generation) = ending else {
            Issue.record("the ending was not durably committed"); return
        }

        // The transcript arrives after the record is already terminal.
        _ = try store.settleEvidence(
            id, expecting: generation,
            output: RetainedOutput(standardOutput: Transcript(text: "half an answer")),
            containment: .unchecked, sawEOF: false)

        // Reopened from disk, because in-memory success proves nothing about
        // what a later process would read.
        let reopened = try FileSystemDispatchRecords(root: root).record(id)
        #expect(reopened?.state == .cancelled, "the ending that won is untouched")
        #expect(reopened?.output?.standardOutput.text == "half an answer")
        #expect(reopened?.containment == .unchecked, "never `clean` — nothing was verified")
        #expect(reopened?.sawEOF == false, "an unfinished stream says so rather than implying complete")
    }
}
```

- [ ] **Step 2: Run it and watch it fail**

Run: `mcp__xcode__RunSomeTests` → `[{targetName: "CoworkKitTests", testIdentifier: "RecordEvidenceTests"}]`
Expected: build failure — `settleEvidence` does not exist.

- [ ] **Step 3: Write the failing durability test**

```swift
    @Test func `a rename that lands but does not flush is neither success nor failure`() throws {
        // The install order is: flush the staged file, rename it over, flush the
        // directory. If that LAST flush fails the new record is already visible
        // — so reporting a plain fault leaves a caller that will not act on an
        // ending anyone can read back, and reporting success claims a durability
        // nobody has.
        let store = try FileSystemDispatchRecords(root: root, flushingDirectory: .failing)
        let id = try seeded(in: store)

        let outcome = try store.settle(id, as: Verdict(state: .cancelled, strength: .exitCodeOnly),
                                       with: nil)

        guard case .installedButNotFlushed = outcome else {
            Issue.record("a post-rename flush failure was reported as \(outcome)"); return
        }
        #expect(try store.record(id)?.state == .cancelled,
                "and the record IS visible, which is exactly why this is its own case")
    }
```

- [ ] **Step 4: Implement generation, `settleEvidence`, and the three-valued result**

`Stored` gains `generation: UInt64`, `containment: Containment`, `sawEOF: Bool`. `install` returns
`Durability`, distinguishing a `replaceItemAt` failure (nothing installed) from a directory-flush
failure (installed, durability unknown). `settleEvidence` reads, checks the generation, and rewrites
only the settlement fields.

- [ ] **Step 5: Split the capability**

`DispatchRecordsReading` is what `status` and `wait` receive. The mutating `DispatchRecords` is
constructed by `Registry` and never handed out. Audit every existing `write`/`start`/`settle` call
site in this same step — a surviving alias is the whole of F13.

- [ ] **Step 6: Run everything**

Run: `mcp__xcode__RunAllTests`
Expected: 410 existing green + the new ones. Existing `FileSystemDispatchRecordsTests` will need their
call sites updated for the return value — that is mechanical, but read each one: a test that ignored a
thrown error and now ignores a `Durability` is a test that stopped checking something.

- [ ] **Step 7: Commit**

```bash
git add -A && git commit -m "feat: the store can hold evidence that arrives after the ending

Cancel commits the ending first and the worker's transcript arrives after
— which the store had no way to accept, so a cancelled worker's partial
answer was simply lost. Evidence now settles separately, generation
checked, leaving the verdict that won untouched.

And a directory flush that fails AFTER the rename is now its own answer.
The record is visible at that point, so calling it a fault leaves a
readable ending nobody acts on, and calling it success claims durability
nobody has."
```

---

- [ ] **Milestone 2: A seam the races can actually be tested through**

**Closes:** F9 (the defence tests do not discriminate) — the enabling milestone for every race test
that follows.

**Delivered behaviour:** A `ProcessControl` protocol wrapping `posix_spawn`, `waitid`, `killpg` and
`waitpid`, with the real implementation and a recording fake. The fake can force pid reuse, delay an
exit notification, and assert ordering — none of which is possible against raw syscalls.

**Demo:** A test that forces a pid to be reused between exit-observation and reap, and proves no
signal was sent to the reused identifier. This is the F1 test the design promised and v1 never
implemented.

**Why second.** Round 2's sharpest finding was that most defending tests would pass against a wrong
implementation. Without an injectable seam, "cancel after exit but before reap, with forced identifier
reuse" cannot be written at all — you would be waiting on the kernel to recycle a number.

**Files:**
- Create: `Sources/CoworkKit/ProcessControl.swift`, `Tests/CoworkKitTests/Fakes/RecordingProcessControl.swift`, `Tests/CoworkKitTests/ProcessControlTests.swift`

**Interfaces produced:**
```swift
protocol ProcessControl: Sendable {
    func spawn(_ invocation: Invocation, in workspace: ResolvedWorkspace?,
               environment: [String: String],
               stdio: (input: Pipe, output: Pipe, errors: Pipe)) throws -> pid_t
    /// Status WITHOUT reaping. The zombie keeps the group id reserved.
    func statusWithoutReaping(_ pid: pid_t, blocking: Bool) throws -> siginfo_t?
    func signalGroup(_ group: pid_t, _ signal: Int32) -> Int32
    func groupIsGone(_ group: pid_t) -> Bool
    func reap(_ pid: pid_t) throws -> Int32
}
```

The fake records every call in order, so a test can assert *"no `signalGroup` occurred after `reap`"*
— which is the actual claim, and is unassertable otherwise.

- [ ] **Step 1: Write the failing forced-reuse test**

```swift
    @Test func `nothing is signalled after the identifier has been freed`() async throws {
        // The pid-reuse defence: a zombie keeps its group id reserved, so
        // killing the group while the leader is un-reaped is safe and killing
        // it afterwards is not. Waiting for the kernel to recycle a number is
        // not a test; forcing it is.
        let control = RecordingProcessControl()
        control.willReuse(pid: 4242, asUnrelatedGroupLeaderAfterReap: true)
        ...
        #expect(!control.signalledAnyGroupAfterReaping,
                "a group signal after the reap can only land on a stranger")
    }
```

- [ ] **Step 2–6: Run red, implement `ProcessControl` and the fake, run green, commit**

`RealProcessControl` wraps the existing syscalls **with no behaviour change** — the flags, the
`WNOWAIT`, the `killpg` ordering all move verbatim.

---

- [ ] **Milestone 3: One owner for a worker, with an explicit phase**

**Closes:** F4 (actor re-entrancy between `run` and `terminate`), F10 (M1/M2 did not compile).

**Delivered behaviour:** `actor Guardian` owns process identity through a phase machine. Dispatch
handlers may only resume a continuation — every `waitid`, `killpg` and `waitpid` happens after
re-entering the actor and passing a phase check. Exactly one internal path reaps.

**Demo:** Force `terminate()` to suspend in its grace period, deliver the exit event so `run()`
resumes, then let `terminate()` continue — and prove through the recording fake that exactly one reap
occurred and no signal followed it.

**Interfaces produced:**
```swift
actor Guardian {
    enum Phase: Equatable {
        case notSpawned
        case live(Identity)
        case exitObserved(Identity, ExitStatus)
        case terminating(Identity, Cause)      // .cancelled | .timedOut | .shutdown
        case reaped(FinalStatus)
    }
    func launch(under registry: Registry, as id: DispatchID) async
    func terminate(_ cause: Cause, generation: Generation) async -> Containment
}
```

**Compiling path, stated because v1's did not exist.** `Spawner` and `ProcessSpawner` are **deleted**
in this milestone, not adapted. `Dispatcher` moves to the guardian directly. There is no
`runSynchronously()` bridge, because a sync caller cannot cross an actor boundary and pretending
otherwise is what made v1 unbuildable.

---

- [ ] **Milestone 4: Waiting on events, with the drain protocol carried forward**

**Closes:** F8 (unbounded drain, and cancel-then-close without a barrier).

**Delivered behaviour:** kqueue-backed waiting. Each read event drains **to a byte budget**, not to
`EAGAIN`, because a continuously writing grandchild keeps a pipe readable forever. Stream shutdown is
cutoff → bounded drain → cancel source → **await the source's cancel handler** → close the
`FileHandle` → freeze. Whether EOF was observed is recorded rather than assumed.

**Demo:** A grandchild that keeps writing after its parent exits — the dispatch settles promptly, the
tail the worker actually wrote is present, and `sawEOF` is `false`.

**Also tested here, because v1 promised them and never wrote them:** exit before source creation;
exit between creation and activation; exit immediately after activation; normal exit and signal exit;
a child leading its own group; no zombie remaining after settlement.

**The concurrency test must go through the production path.** v1's twelve-guardian test bypassed
`ProcessSpawner` and would have passed on twelve blocked threads. This one dispatches through
`Dispatcher` and asserts thread count, not just elapsed time.

---

- [ ] **Milestone 5: The authority, with outcomes that mean what they say**

**Closes:** F14 (a blocking fsync stalling the whole control plane), F15 (illegal ≠ lost).

**Interfaces produced:**
```swift
actor Registry {
    enum Claim: Equatable {
        case won(Generation)
        case lost(terminal: DispatchState)        // ONLY ever a terminal state
        case refused(DispatchRecordRefusal)       // illegal transition — not a lost race
        case persistenceFault(String)
        case installedButNotFlushed(Generation)   // visible; durability unknown
    }
}
```

**On F14, and this is a judgement rather than a mechanical fix.** The atomicity argument survived
review, but one actor blocking on `fsync` stalls every other dispatch's cancel, registration and
shutdown. The compare-and-set moves *inside* the store, which runs it on its own serial executor; the
registry awaits a single transaction that validates and commits atomically, and never pre-reads.
That keeps the indivisibility while giving the head-of-line blocking to storage rather than to the
control plane.

---

- [ ] **Milestone 6: Dispatch returns early — and everything that must be true before it may**

**Closes:** F6 (orphan windows across milestones), F11 (`start` starts nothing), F12 (`wait` has no
race protocol).

**Delivered behaviour:** `dispatch` returns an identifier immediately. **In the same milestone**, and
not one commit later: the guardian's top-level catch, the completion monitor, the unregistration
protocol, the clean-EOF shutdown barrier, and `wait`.

**Why they are one milestone.** v1 shipped non-blocking dispatch in M4 and the lifetime guarantees in
M8. Every existing test stayed green in between because the tests for those failures did not exist
yet — a four-milestone window where a clean disconnect orphans a worker and a guardian throw strands a
record forever. That window must not exist in any commit.

```swift
struct LiveSlot {
    let guardian: Guardian
    let task: Task<Void, Never>
    var phase: LaunchPhase       // .reserved | .launching | .live | .settling
    let generation: Generation
}
```

A slot is **reserved before** the guardian's start gate is released, so an immediate-exit worker
cannot finish and unregister before it is recorded.

`wait` registers its waiter **inside the actor turn** that read the record; settlement resumes every
waiter exactly once; a timeout removes only its own waiter and re-reads before returning.

---

- [ ] **Milestone 7: The launch handshake, and a state that is true while it runs**

**Closes:** F7 (`queued` is false during the spawn window), and the identity-ownership contradiction.

`authorizeLaunch` → spawn → `registerSpawn` returning `continue | terminateBecause(ending)`.

Two corrections to v1's version:
- **Registration carries a slot token and generation, not a raw pid/pgid.** The registry does not need
  the number to decide whether an ending won, and holding it contradicts the guardian's exclusive
  ownership.
- **A durable `launching` state.** ADR 018 defines `queued` as *no worker has received task content* —
  but for an argv backend the task is delivered **by** the spawn. So `authorizeLaunch` moves the
  record to `launching` before the spawn, and `status` tells the truth during the window. This is a
  lifecycle addition and goes in `decisions-to-audit.md`.

---

- [ ] **Milestone 8: `cancel`**

Claim durably; only `.won` commands the guardian; the signal-induced exit loses; evidence settles
afterwards through M1's transaction; containment is `unchecked`.

---

- [ ] **Milestone 9: Timeout claims before it kills**

**Closes:** F1.

The deadline produces an **observation**, not a kill. The registry durably claims `timed_out`; only
`.won` authorises `terminate(.timedOut, generation:)`. The signal-induced exit then loses, exactly as
cancel's does.

v1 left timeout inside the guardian and gave only cancel the protocol — so a deadline could signal,
the exit could reach the registry first, and the record would commit `failed` for work that was
actually stopped by its ceiling. Deterministic races here for timeout vs normal exit, timeout vs
cancel, and timeout vs a worker declaration.

---

## Self-review

**Coverage.** F1→M9, F2/F3/F13/F15→M1, F4/F10→M3, F5→M6, F6→M6, F7→M7, F8→M4, F9→M2 (and every
milestone's tests), F11/F12→M6, F14→M5.

**The honest cost.** v1 was eight milestones; this is nine with a much larger first and second. The
store change and the process-control seam are both prerequisites that v1 assumed away — and both were
found by review rather than by building, which is the cheapest place to find them.

**Carried deliberately.** M5 moves the compare-and-set into the store rather than keeping it in the
actor. That is a change to the design's stated mechanism, made because round 2 showed the actor-held
version trades re-entrancy for control-plane stalling. The design document must be updated to match
before M5 begins.
