# Completing the terminal states — `cancelled` Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make `cancelled` — the sixth and last ADR 018 terminal state — reachable and correct, by splitting cowork's decide-role from its run-role inside one process.

**Architecture:** An `actor Registry` becomes the sole authority for dispatch records and terminal claims. An `actor Guardian`, one per dispatch, exclusively owns a worker's pid, process group, signalling and reaping, and holds one `Task` that waits. Blocking polling in `Spawner` (`waitid`+`usleep`, `poll()` per pipe, a stdin `Thread`) is replaced with `DispatchSource` events surfaced as `CheckedContinuation` and `AsyncStream`, so nothing occupies a thread. `dispatch` stops blocking; `cancel` and `wait` become servable.

**Tech Stack:** Swift 6.2 (strict concurrency), macOS 14, Swift Testing (`@Suite`/`@Test`/`#expect`), `modelcontextprotocol/swift-sdk` 0.12.1, Dispatch, Darwin.

<!-- agent-setup:writing-plans-plan:v1 -->

**Execution default: superpowers:subagent-driven-development.** Inline execution requires a recorded shared-state reason in this plan.

## Global Constraints

- **Verify with Xcode MCP only** (`mcp__xcode__RunAllTests` / `RunSomeTests` / `BuildProject`). Never `swift build` or `swift test`.
- **~410 existing behavioural tests must stay green at every commit.** A reddening test means a *decision* changed, not the plumbing — stop and surface it.
- **TDD, red first, per behaviour.** Write the test, run it, see it fail for the stated reason, then implement.
- **Never test file contents.** No test may assert on source text or imports.
- Suite names equal file names. Test names are short and verb-first.
- Test payloads are conspicuous and never destructive. Injection-shaped strings name the canary `/tmp/cowork-must-not-exist`, and the test asserts it does not exist.
- **Commits allowed; no pushes** unless explicitly asked.
- `CoworkKit` must not import MCP.
- Containment is **never** reported `clean` — `unchecked` is the honest value until ADR 022 clause 7 discovery exists.
- This milestone is **knowingly non-conformant with ADR 022 clause 2** (a dispatch does not survive client exit). Say so; do not quietly ship it.

---

## File Structure

| File | Responsibility | Fate |
|---|---|---|
| `Sources/CoworkKit/Guardian.swift` | **new** — `actor Guardian`: owns pid/pgid/sources/kill/reap for one dispatch | create |
| `Sources/CoworkKit/Registry.swift` | **new** — `actor Registry`: sole committer, claim transaction, launch handshake, live guardians | create |
| `Sources/CoworkKit/WorkerProcess.swift` | **new** — the spawn *setup* only, lifted verbatim out of `Spawner` | create |
| `Sources/CoworkKit/Spawner.swift` | shrinks to the `Spawner` protocol + `ProcessSpawner` conformance delegating to `Guardian` | modify |
| `Sources/CoworkKit/Dispatcher.swift` | decides and refuses; hands accepted work to the registry | modify |
| `Sources/cowork/main.swift` | async handlers; `+cancel`, `+wait`; shutdown barrier | modify |
| `Tests/CoworkKitTests/GuardianTests.swift` | **new** — process identity, waiting, containment | create |
| `Tests/CoworkKitTests/RegistryTests.swift` | **new** — claim atomicity, handshake, races | create |
| `Tests/CoworkKitTests/CancellationTests.swift` | **new** — the cancel race end to end | create |

`Spawner.swift` is 380 lines doing four jobs. Splitting the spawn setup into `WorkerProcess.swift` and the waiting into `Guardian.swift` is part of this work, not unrelated refactoring: the design requires one owner for identity-and-reaping, and that owner needs to be a type.

---

- [ ] **Milestone 1: A worker's identity lives in one actor**

**Delivered behaviour:** Spawning, waiting, killing and reaping move into `actor Guardian`, which owns the pid and pgid as isolated state. `dispatch` still blocks — nothing user-visible changes yet — but the ownership rule the whole design rests on is now enforced by the compiler rather than by a comment.

**Demo:** `RunAllTests` — 410 passing, zero behaviour change. Plus a new test showing a `Guardian`'s pid cannot be read from outside it.

**Use-cases evidence:** `dispatch.containment.*` rows unchanged and still verified.

**Files:**
- Create: `Sources/CoworkKit/WorkerProcess.swift`
- Create: `Sources/CoworkKit/Guardian.swift`
- Create: `Tests/CoworkKitTests/GuardianTests.swift`
- Modify: `Sources/CoworkKit/Spawner.swift`

**Interfaces:**
- Consumes: `Invocation`, `ResolvedWorkspace`, `ExecutionBound`, `DispatchID`, `DeclarationChannel`, `ChildEnvironment`, `CompletedRun`, `Transcript`.
- Produces:
  ```swift
  struct WorkerProcess {                       // spawn setup only
      static func spawn(_ invocation: Invocation,
                        in workspace: ResolvedWorkspace?,
                        environment: [String: String],
                        stdio: (input: Pipe, output: Pipe, errors: Pipe))
          throws -> pid_t
  }
  actor Guardian {
      init(invocation: Invocation, workspace: ResolvedWorkspace?,
           bound: ExecutionBound, mark: DispatchID?, channel: DeclarationChannel?)
      func run() throws -> CompletedRun        // still synchronous in M1
      var processGroup: pid_t? { get }         // isolated; readable only via await
  }
  ```

- [ ] **Step 1: Write the failing test for isolated identity**

Create `Tests/CoworkKitTests/GuardianTests.swift`:

```swift
@testable import CoworkKit
import Foundation
import Testing

/// One worker, one owner. The pid and the process group are the guardian's and
/// nobody else's — which is what keeps observe, kill and reap in one place.
@Suite
struct GuardianTests {

    @Test func `leads its own process group, and knows which`() async throws {
        let guardian = Guardian(
            invocation: Invocation(executable: "/bin/sh", arguments: ["-c", "exit 0"]),
            workspace: nil, bound: .default, mark: nil, channel: nil)

        _ = try await guardian.run()

        let group = await guardian.processGroup
        #expect(group != nil, "a guardian that ran knows the group it made")
        #expect(group != getpgrp(), "and it is never cowork's own")
    }
}
```

- [ ] **Step 2: Run it and watch it fail**

Run: `mcp__xcode__RunSomeTests` with `[{targetName: "CoworkKitTests", testIdentifier: "GuardianTests"}]`
Expected: FAIL to build — "cannot find 'Guardian' in scope".

- [ ] **Step 3: Lift the spawn setup out, unchanged**

Create `Sources/CoworkKit/WorkerProcess.swift`. Move `demand`, the `posix_spawn_file_actions_*` / `posix_spawnattr_*` sequence, the `argv`/`envp` `strdup` block and the `posix_spawn` call **verbatim** from `Spawner.swift`. Keep `SpawnFailure` where it is and re-export it. Do not change a single flag: `POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF` and `posix_spawnattr_setpgroup(&attributes, 0)` are load-bearing.

- [ ] **Step 4: Create the guardian around it**

Create `Sources/CoworkKit/Guardian.swift`:

```swift
import Darwin
import Foundation

/// One worker's whole life, owned in one place.
///
/// The pid and the process group are isolated state on purpose. The pid-reuse
/// defence works only because ONE owner runs the sequence — observe without
/// reaping, kill the group while the zombie still reserves its number, then
/// reap. Handing a bare group id to something else is what breaks it
/// (ADR 022 clause 8).
public actor Guardian {
    private let invocation: Invocation
    private let workspace: ResolvedWorkspace?
    private let bound: ExecutionBound
    private let mark: DispatchID?
    private let channel: DeclarationChannel?

    private var identity: (pid: pid_t, group: pid_t)?

    public init(invocation: Invocation, workspace: ResolvedWorkspace?,
                bound: ExecutionBound, mark: DispatchID?, channel: DeclarationChannel?) {
        self.invocation = invocation
        self.workspace = workspace
        self.bound = bound
        self.mark = mark
        self.channel = channel
    }

    public var processGroup: pid_t? { identity?.group }
}
```

Then move the body of `ProcessSpawner.run` into `Guardian.run()`, setting `identity = (pid, pid)` immediately after `WorkerProcess.spawn` returns — the child leads its own group, so the group id equals the pid.

- [ ] **Step 5: Make `ProcessSpawner` delegate**

In `Spawner.swift`, replace the body of `ProcessSpawner.run` with a call through a guardian, keeping the protocol signature exactly as it is so no caller or test changes:

```swift
public func run(_ invocation: Invocation, in workspace: ResolvedWorkspace?,
                within bound: ExecutionBound, markedAs dispatch: DispatchID? = nil,
                offering channel: DeclarationChannel? = nil) throws -> CompletedRun {
    let guardian = Guardian(invocation: invocation, workspace: workspace,
                            bound: bound, mark: dispatch, channel: channel)
    // Synchronous still. Milestone 2 removes the blocking; this milestone only
    // moves who owns it.
    return try guardian.runSynchronously()
}
```

- [ ] **Step 6: Run everything**

Run: `mcp__xcode__RunAllTests`
Expected: 411 passing (410 + the new one), 16 pre-existing `unimplemented()` failures. **Any other red is a decision changed by accident — stop.**

- [ ] **Step 7: Commit**

```bash
git add Sources/CoworkKit/Guardian.swift Sources/CoworkKit/WorkerProcess.swift \
        Sources/CoworkKit/Spawner.swift Tests/CoworkKitTests/GuardianTests.swift
git commit -m "refactor: one owner for a worker's identity

The pid-reuse defence holds only because a single scope runs observe →
kill → reap in order. Making that owner an actor turns the rule from a
comment into something the compiler enforces: the pid and process group
are isolated state, so nothing else can be handed a bare group id.

No behaviour change. The spawn setup moved verbatim — every flag in it
was derived from a measured defect."
```

---

- [ ] **Milestone 2: Waiting without occupying a thread**

**Delivered behaviour:** The `waitid`+`usleep(20_000)` loop, the two 50 ms `poll()` drains and the stdin `Thread` are replaced by `DispatchSource` events surfaced as a `CheckedContinuation` and an `AsyncStream`. `Guardian.run()` becomes `async`. Many concurrent dispatches no longer cost a thread each.

**Demo:** 12 concurrent guardians each running a 2-second worker complete in ~2 seconds, not serialised — proving no thread starvation. Plus every existing spawner and deadline test still green.

**Use-cases evidence:** `dispatch.containment.*` and `dispatch.lifecycle.a_worker_that_never_finishes_*` re-verified.

**Files:**
- Modify: `Sources/CoworkKit/Guardian.swift`
- Modify: `Tests/CoworkKitTests/GuardianTests.swift`

**Interfaces:**
- Consumes: `WorkerProcess.spawn` from Milestone 1.
- Produces: `func run() async throws -> CompletedRun`; `func terminate() async` (SIGTERM → grace → SIGKILL → verify → reap).

- [ ] **Step 1: Write the failing concurrency test**

Add to `GuardianTests.swift`:

```swift
    @Test func `many workers at once do not queue behind each other`() async throws {
        // The reason not to block: a cooperative thread that waits on a child
        // is a thread no other dispatch can use. Twelve two-second workers on a
        // machine with fewer than twelve cores must still finish in about two
        // seconds, not twelve.
        let started = ContinuousClock.now
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<12 {
                group.addTask {
                    let guardian = Guardian(
                        invocation: Invocation(executable: "/bin/sh",
                                               arguments: ["-c", "sleep 2"]),
                        workspace: nil, bound: .default, mark: nil, channel: nil)
                    _ = try await guardian.run()
                }
            }
            try await group.waitForAll()
        }

        #expect(ContinuousClock.now - started < .seconds(8),
                "they overlapped; nothing was waiting on a thread")
    }
```

- [ ] **Step 2: Run it and watch it fail**

Run: `mcp__xcode__RunSomeTests` on `GuardianTests`
Expected: FAIL — either a build error (`run()` is not `async`) or, once made `async` over the blocking body, an elapsed time near 24 s.

- [ ] **Step 3: Replace the wait with a process source**

In `Guardian.swift`:

```swift
    /// The child's exit, without reaping it.
    ///
    /// The source is a NOTIFICATION and nothing more. It cannot get a status,
    /// tell a signal from an exit code, or hold the zombie that reserves the
    /// process-group id — `waitid(…WNOWAIT)` still does all three. What it
    /// replaces is the polling.
    private func exited(_ pid: pid_t) async -> siginfo_t {
        await withCheckedContinuation { continuation in
            let source = DispatchSource.makeProcessSource(
                identifier: pid, eventMask: .exit, queue: queue)
            let latch = OnceLatch(continuation)

            source.setEventHandler { latch.resume(status(of: pid)) }
            source.activate()

            // Closes exit-before-activation. The child can be a zombie already,
            // and no documented guarantee says activating afterwards synthesises
            // the missed event — so ask once, here, rather than assume.
            if let already = statusIfExited(pid) { latch.resume(already) }
        }
    }
```

`OnceLatch` wraps the continuation so a double resume is impossible; `CheckedContinuation` traps on double-resume, which is the behaviour we want during development.

- [ ] **Step 4: Replace the drains with an AsyncStream**

```swift
    /// A pipe as bytes, ending when we say so rather than when the pipe does.
    ///
    /// EOF may never arrive: a grandchild in another process group can hold the
    /// write end open for its whole life. So the stream is finished by the
    /// guardian after a bounded final drain, and `onTermination` closes the
    /// descriptor. `for await` then IS the drain, and the stream finishing IS
    /// the transcript freeze.
    private func bytes(of handle: FileHandle) -> AsyncStream<Data> {
        AsyncStream { continuation in
            let descriptor = handle.fileDescriptor
            _ = fcntl(descriptor, F_SETFL, O_NONBLOCK)
            let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
            source.setEventHandler {
                // To EAGAIN, not one read: a single read per event drops bytes.
                while let chunk = readAvailable(descriptor) { continuation.yield(chunk) }
            }
            continuation.onTermination = { _ in source.cancel(); try? handle.close() }
            source.activate()
        }
    }
```

- [ ] **Step 5: Order the shutdown explicitly**

In `run()`, after the exit is observed:

```swift
        // 1 cutoff · 2 bounded final drain · 3 finish the streams ·
        // 4 await their termination · 5 freeze · 6 only then report.
        //
        // Skipping 4 publishes a transcript a handler may still be appending
        // to, so what `status` returns and what is on disk can differ.
        let transcript = await frozenTranscripts()
```

Record whether EOF was actually seen; if it was not, the stream is not complete and `Transcript.isComplete` must say so.

- [ ] **Step 6: Run everything**

Run: `mcp__xcode__RunAllTests`
Expected: 412 passing. Watch specifically that these four stay green — they are the measured defects this rewrite could silently undo:
`returns when the child exits even if a grandchild holds the pipe open`,
`returns even when a grandchild keeps writing after the worker exits`,
`bounds a worker that never reads the task it was given`,
`a worker does not outlive the run that started it`.

- [ ] **Step 7: Commit**

```bash
git add Sources/CoworkKit/Guardian.swift Tests/CoworkKitTests/GuardianTests.swift
git commit -m "refactor: wait on events, not on a thread

waitid+usleep, poll() per pipe and a stdin Thread became a process
source, two read sources and a write source. Nothing blocks, so twelve
concurrent workers cost twelve tasks rather than twelve threads.

The process source is a NOTIFICATION only — it cannot get a status
without reaping, tell a signal from an exit, or hold the zombie that
reserves the group id. waitid(WNOWAIT) still does all three. And a
non-reaping check right after activation closes exit-before-activation,
which no documented guarantee covers."
```

---

- [ ] **Milestone 3: One authority, and a claim that cannot be split**

**Delivered behaviour:** `actor Registry` becomes the only thing that commits a record. `claim(_:_:)` validates and durably writes **without suspending**, so two racing claims cannot both win. A persistence failure returns a fault and authorises nothing.

**Demo:** Two claims racing a deliberately slowed fsync — exactly one returns `won`, the other `lost(cancelled)`. Then a claim whose fsync fails returns a fault and performs no termination.

**Use-cases evidence:** new row `dispatch.lifecycle.exactly_one_ending_survives`.

**Files:**
- Create: `Sources/CoworkKit/Registry.swift`
- Create: `Tests/CoworkKitTests/RegistryTests.swift`

**Interfaces:**
- Consumes: `DispatchRecords` (stays **synchronous**, deliberately), `Verdict`, `DispatchID`, `Guardian`.
- Produces:
  ```swift
  actor Registry {
      enum Claim: Equatable { case won, lost(DispatchState), fault(String) }
      init(records: DispatchRecords)
      func claim(_ id: DispatchID, _ verdict: Verdict,
                 with output: RetainedOutput?) -> Claim
  }
  ```

- [ ] **Step 1: Write the failing race test**

Create `Tests/CoworkKitTests/RegistryTests.swift`:

```swift
@testable import CoworkKit
import Foundation
import Testing

/// The one place an ending is decided. Everything here is about exactly one
/// ending surviving, however many claimants there are.
@Suite
struct RegistryTests {

    @Test func `two claims race and exactly one wins`() async throws {
        // An actor is RE-ENTRANT at a suspension point. If `claim` read the
        // record and then awaited the write, a second claim would enter, read
        // the same non-terminal state, and also win — publishing two endings.
        // Atomic rename makes each write atomic; it is not a compare-and-swap.
        let registry = Registry(records: try store())
        let id = try seedRunningDispatch(in: registry)

        async let first = registry.claim(id, Verdict(state: .cancelled, strength: .exitCodeOnly), with: nil)
        async let second = registry.claim(id, Verdict(state: .failed, strength: .exitCodeOnly), with: nil)
        let outcomes = await [first, second]

        #expect(outcomes.filter { $0 == .won }.count == 1, "one ending, not two")
        #expect(outcomes.contains { if case .lost = $0 { true } else { false } })
    }
}
```

- [ ] **Step 2: Run it and watch it fail**

Run: `mcp__xcode__RunSomeTests` on `RegistryTests`
Expected: FAIL to build — "cannot find 'Registry' in scope".

- [ ] **Step 3: Write the registry**

Create `Sources/CoworkKit/Registry.swift`:

```swift
import Foundation

/// The sole authority. It alone commits a record and decides what an
/// observation MEANS; a guardian reports "the worker exited 3" and never
/// "this dispatch failed" (ADR 029 clause 5).
public actor Registry {
    public enum Claim: Equatable {
        case won
        /// Carries the ending that stood, so the loser learns what won rather
        /// than merely that it lost (ADR 018 clause 5).
        case lost(DispatchState)
        case fault(String)
    }

    private let records: DispatchRecords
    private var guardians: [DispatchID: Guardian] = [:]

    public init(records: DispatchRecords) { self.records = records }

    /// Validate and commit as ONE indivisible step.
    ///
    /// Deliberately not `async` inside: the store's write is synchronous, so
    /// this method never suspends, so actor isolation IS the atomicity. Add an
    /// `await` between the check and the commit and two claimants can both
    /// read non-terminal state and both win.
    public func claim(_ id: DispatchID, _ verdict: Verdict,
                      with output: RetainedOutput?) -> Claim {
        do {
            try records.settle(id, as: verdict, with: output)
            return .won
        } catch let refusal as DispatchRecordRefusal {
            if case let .alreadyTerminal(_, state) = refusal { return .lost(state) }
            if case let .illegalEnding(_, from, _) = refusal { return .lost(from) }
            return .fault("\(refusal)")
        } catch {
            // Never `.won`. Killing a worker on a claim that was not durably
            // recorded is the inverse of the lie this ordering prevents.
            return .fault("\(error)")
        }
    }
}
```

- [ ] **Step 4: Run it and watch it pass**

Run: `mcp__xcode__RunSomeTests` on `RegistryTests`
Expected: PASS.

- [ ] **Step 5: Write the failing persistence-fault test**

```swift
    @Test func `a claim that could not be written authorises nothing`() async throws {
        // The inverse lie: killing a worker on the strength of an ending that
        // never reached the disk. `status` would then report the pre-cancel
        // state for work that is already dead.
        let registry = Registry(records: RefusingStore())

        let outcome = await registry.claim(DispatchID(value: "d_X"),
                                           Verdict(state: .cancelled, strength: .exitCodeOnly),
                                           with: nil)

        guard case .fault = outcome else {
            Issue.record("a failed write reported something other than a fault"); return
        }
    }
```

- [ ] **Step 6: Run it, then run everything**

Run: `mcp__xcode__RunSomeTests` on `RegistryTests`, then `mcp__xcode__RunAllTests`
Expected: RegistryTests all pass; 414 passing overall.

- [ ] **Step 7: Commit**

```bash
git add Sources/CoworkKit/Registry.swift Tests/CoworkKitTests/RegistryTests.swift
git commit -m "feat: one authority, and a claim that cannot be split

An actor is re-entrant at every suspension point, so 'the actor is the
lock' is only true if the lock-holder never awaits. `claim` validates and
commits with no suspension between the two, which is why the store stays
synchronous — that is a decision, not an oversight.

A write that fails returns a fault and authorises no termination. Killing
a worker on an ending that never reached the disk is the inverse of the
lie the claim-before-kill ordering exists to prevent."
```

---

- [ ] **Milestone 4: `dispatch` returns while the work runs, and `wait` collects it**

**Delivered behaviour:** `dispatch` writes the record, starts a guardian, and returns an identifier immediately. `wait(id, timeout)` blocks the *call* until the dispatch settles and never cancels anything. The MCP handlers become `async`.

**Demo:** Through the built binary — `dispatch` to a 5-second worker returns in milliseconds; `status` shows `running`; `wait` returns `succeeded` about five seconds later.

**Use-cases evidence:** new row `dispatch.lifecycle.dispatch_returns_while_the_work_runs`; existing `dispatch.start.*` re-verified.

**Files:**
- Modify: `Sources/CoworkKit/Registry.swift`, `Sources/CoworkKit/Dispatcher.swift`, `Sources/cowork/main.swift`
- Modify: `Tests/CoworkKitTests/DispatcherTests.swift` (fills the existing `returns while the work is still running` placeholder)

**Interfaces:**
- Produces: `Registry.start(_:guardian:) async`, `Registry.wait(_:for:) async -> DispatchRecord`, `Dispatcher.dispatch(...) async throws(Failure) -> DispatchID`.

- [ ] **Step 1: Fill the existing placeholder as a failing test**

Replace `unimplemented()` at `Tests/CoworkKitTests/DispatcherTests.swift` in `returns while the work is still running`:

```swift
    @Test func `returns while the work is still running`() async throws {
        // The whole reason cancel is impossible today: a synchronous handler
        // holds the only thread, so no second call has a moment to arrive.
        let started = ContinuousClock.now
        let id = try await dispatcher.dispatch(task: "slow", backend: "slow",
                                               workspace: .unconfined)

        #expect(ContinuousClock.now - started < .seconds(1), "it did not wait for the worker")
        let record = try records.record(id)
        #expect(record?.state == .running || record?.state == .queued)
    }
```

- [ ] **Step 2: Run it and watch it fail**

Run: `mcp__xcode__RunSomeTests` on `DispatcherTests/returns while the work is still running`
Expected: FAIL — elapsed exceeds one second, because dispatch still blocks.

- [ ] **Step 3: Give the registry a start and a wait**

```swift
    /// Retain the guardian and its task. The work outlives the call that asked
    /// for it, so it cannot be a child task of that call — this actor owns it,
    /// which is the same ownership ADR 029 clause 3 gives the station.
    func start(_ id: DispatchID, guardian: Guardian) {
        guardians[id] = guardian
    }

    /// Bound how long the CALL waits. Never the dispatch (ADR 019 clause 7):
    /// expiry returns the live state and cancels nothing.
    func wait(_ id: DispatchID, for limit: Duration) async throws -> DispatchRecord? { ... }
```

- [ ] **Step 4: Make dispatch hand off instead of blocking**

In `Dispatcher.dispatch`, replace the `spawner.run(...)` call and the settle that follows with: build the guardian, `await registry.start(id, guardian:)`, return `id`. The guardian's task reports its observation to the registry when it finishes.

- [ ] **Step 5: Make the handlers async and add `wait`**

In `main.swift`, make `dispatched`/`reported` `async`, add a `wait` tool to `ListTools` and a `waited` handler with `id` and `timeout_seconds`.

- [ ] **Step 6: Run everything**

Run: `mcp__xcode__RunAllTests`
Expected: 415 passing, 15 `unimplemented()` failures — one fewer than before, because the placeholder is now real.

- [ ] **Step 7: Demo through the binary and commit**

```bash
python3 scripts/dispatch.py slow - --config /tmp/demo.toml <<< "go"
# expect: an identifier back immediately, state running, then wait → succeeded
git add -A && git commit -m "feat: dispatch returns while the work is still running

The synchronous handler was the whole blocker: it held the only thread,
so no cancel had a moment to arrive. Work now runs under a guardian the
registry retains, and `wait` replaces the blocking that was deleted —
bounding the CALL, never the dispatch."
```

---

- [ ] **Milestone 5: A cancel cannot land in the gap where the worker has no identity**

**Delivered behaviour:** The launch handshake — `authorizeLaunch` → spawn → `registerSpawn` — closes the window between `posix_spawn` returning and the pgid being known. A cancel arriving inside that window is held at registration and returns a termination order; a cancel arriving while `queued` makes the spawn never happen.

**Demo:** A test with a barrier immediately after `posix_spawn` returns: cancel, release, and the worker is contained rather than orphaned behind a terminal record.

**Use-cases evidence:** new row `dispatch.lifecycle.a_cancel_never_leaves_a_worker_behind_a_terminal_record`.

**Files:**
- Modify: `Sources/CoworkKit/Registry.swift`, `Sources/CoworkKit/Guardian.swift`
- Create: `Tests/CoworkKitTests/CancellationTests.swift`

**Interfaces:**
- Produces:
  ```swift
  enum Launch: Equatable { case proceed, refused(DispatchState) }
  enum Order: Equatable { case `continue`, terminateBecause(DispatchState) }
  func authorizeLaunch(_ id: DispatchID) -> Launch
  func registerSpawn(_ id: DispatchID, pid: pid_t, group: pid_t) -> Order
  ```

- [ ] **Step 1: Write the failing barrier test**

Create `Tests/CoworkKitTests/CancellationTests.swift`:

```swift
@testable import CoworkKit
import Foundation
import Testing

/// The window nobody sees until it bites: between `posix_spawn` returning and
/// the process group being registered, a cancel can commit a terminal record
/// over a worker that is about to start.
@Suite
struct CancellationTests {

    @Test func `a cancel inside the spawn window still contains the worker`() async throws {
        let marker = "cowork-launch-\(UUID().uuidString)"
        let barrier = Barrier()
        let registry = Registry(records: try store())
        let id = try seedQueuedDispatch(in: registry)

        let guardian = Guardian(
            invocation: Invocation(executable: "/bin/sh",
                                   arguments: ["-c", "sleep 30 && echo \(marker)"]),
            workspace: nil, bound: .default, mark: id, channel: nil,
            pausingAfterSpawn: barrier)

        async let running: Void = guardian.launch(under: registry, as: id)
        await barrier.reachedSpawn()
        _ = await registry.claim(id, Verdict(state: .cancelled, strength: .exitCodeOnly), with: nil)
        await barrier.release()
        _ = try? await running

        #expect(survivors(matching: marker) == 0,
                "registration returned a termination order, and it was obeyed")
    }
}
```

- [ ] **Step 2: Run it and watch it fail**

Run: `mcp__xcode__RunSomeTests` on `CancellationTests`
Expected: FAIL to build first (`launch(under:as:)` and `pausingAfterSpawn` do not exist); once stubbed, FAIL with a surviving process.

- [ ] **Step 3: Add the handshake to the registry**

```swift
    /// Permanently refuse a launch for an already-terminal dispatch. Swift task
    /// cancellation cannot prevent a syscall, so a queued cancellation has to
    /// be refused HERE or the spawn happens anyway.
    func authorizeLaunch(_ id: DispatchID) -> Launch { ... }

    /// Install the worker's identity under the actor's own isolation, and tell
    /// the guardian whether an ending won while it was spawning.
    func registerSpawn(_ id: DispatchID, pid: pid_t, group: pid_t) -> Order { ... }
```

- [ ] **Step 4: Make the guardian obey the order**

```swift
    func launch(under registry: Registry, as id: DispatchID) async throws {
        guard case .proceed = await registry.authorizeLaunch(id) else { return }
        let pid = try WorkerProcess.spawn(...)
        identity = (pid, pid)
        if case let .terminateBecause(ending) = await registry.registerSpawn(id, pid: pid, group: pid) {
            // BEFORE any further I/O — before stdin, before draining. For an
            // argv-delivery backend the task content is disclosed by spawning,
            // so there is nothing later that could repair it.
            await terminate()
            return
        }
        ...
    }
```

- [ ] **Step 5: Run it, then run everything**

Run: `mcp__xcode__RunSomeTests` on `CancellationTests`, then `mcp__xcode__RunAllTests`
Expected: both green; 416 passing.

- [ ] **Step 6: Commit**

```bash
git add -A && git commit -m "feat: close the window between spawning and being known

A cancel landing between posix_spawn returning and the process group
being registered used to commit a terminal record over a worker that then
started — the exact 'reported cancelled while the work runs on' case.

authorizeLaunch refuses permanently for a terminal record, so a queued
cancel means the spawn never happens; registerSpawn returns a termination
order for one that won mid-spawn, obeyed before any further I/O."
```

---

- [ ] **Milestone 6: `cancel` — the sixth terminal state**

**Delivered behaviour:** A `cancel(id)` MCP tool. It claims `cancelled` durably, and only then commands the guardian to contain. A worker exiting from that signal loses the later claim. Containment settles `unchecked`, never `clean`.

**Demo:** Through the built binary: dispatch a 60-second worker, `cancel` it, `status` shows `cancelled` with `containment: unchecked`, and `pgrep` finds no survivor.

**Use-cases evidence:** new row `dispatch.lifecycle.a_dispatch_can_be_stopped_on_purpose`.

**Files:**
- Modify: `Sources/CoworkKit/Registry.swift`, `Sources/cowork/main.swift`, `Tests/CoworkKitTests/CancellationTests.swift`

**Interfaces:**
- Produces: `Registry.cancel(_ id: DispatchID) async -> Claim`.

- [ ] **Step 1: Write the failing cancel-race test**

```swift
    @Test func `a worker killed by our own cancel is never reported as failed`() async throws {
        let registry = Registry(records: try store())
        let id = try startLiveDispatch(in: registry, running: "sleep 30")

        let outcome = await registry.cancel(id)
        #expect(outcome == .won)

        // The guardian now observes exit-by-signal and claims `failed`. It must
        // lose: cowork caused that death, so publishing it as the worker's own
        // failure would be false (ADR 018 clause 7).
        try await Task.sleep(for: .seconds(1))
        #expect(try store.record(id)?.state == .cancelled)
    }
```

- [ ] **Step 2: Run it and watch it fail**

Expected: FAIL to build — `cancel(_:)` does not exist.

- [ ] **Step 3: Implement cancel as claim-then-command**

```swift
    func cancel(_ id: DispatchID) async -> Claim {
        // Claim FIRST. An exit caused by our own signal must lose the race by
        // construction rather than by winning a timing bet (ADR 018 clause 7).
        let outcome = claim(id, Verdict(state: .cancelled,
                                        diagnostics: ["cancelled.requested"],
                                        strength: .exitCodeOnly), with: nil)
        guard outcome == .won else { return outcome }
        // A command to the owner, not a signal from here. The registry never
        // holds a bare group id — that is what broke the pid-reuse defence.
        await guardians[id]?.terminate()
        return .won
    }
```

- [ ] **Step 4: Add the MCP tool**

Add `cancel` to `ListTools` with a required `id` string and `additionalProperties: false`, and a `cancelled(_:)` handler that refuses an unknown or already-settled dispatch by name.

- [ ] **Step 5: Write the failing escaped-helper test**

```swift
    @Test func `cancelling never claims more containment than it verified`() async throws {
        // A helper that leaves the group survives a group kill. `cancelled` is
        // still true — cancellation won the race — but it is not proof that all
        // work stopped, and saying `clean` would be the lie (ADR 022 clause 7).
        let id = try startLiveDispatch(in: registry, running: "setsid sleep 30 & sleep 30")

        _ = await registry.cancel(id)

        let record = try store.record(id)
        #expect(record?.state == .cancelled)
        #expect(record?.containment == .unchecked, "never `clean` until discovery exists")
    }
```

- [ ] **Step 6: Run everything, demo, commit**

Run: `mcp__xcode__RunAllTests` → 418 passing.

```bash
python3 scripts/dispatch.py slow - --config /tmp/demo.toml <<< "go" &
# cancel it, then: status → cancelled, containment: unchecked; pgrep → 0
git add -A && git commit -m "feat: a dispatch can be stopped on purpose

The sixth and last terminal state. Cancel claims durably FIRST and only
then commands the guardian to contain, so the worker's signal-induced
exit loses the later claim — by ordering rather than by timing.

Containment settles `unchecked`, never `clean`: a helper that escapes the
process group survives a group kill, so `cancelled` means cancellation
won the race, not that all work stopped."
```

---

- [ ] **Milestone 7: A worker that finished in time is never reported as timed out**

**Delivered behaviour:** The deadline path checks the child's actual state before claiming a timeout. Scheduler delivery order stops deciding a question about event order.

**Demo:** A worker exiting just inside its ceiling with the process-source callback deliberately delayed reports `succeeded`, not `timed_out`.

**Use-cases evidence:** `dispatch.lifecycle.a_worker_that_never_finishes_*` extended.

**Files:**
- Modify: `Sources/CoworkKit/Guardian.swift`, `Tests/CoworkKitTests/GuardianTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
    @Test func `a worker that finished in time is not reported as timed out`() async throws {
        // "First task-group result wins" answers which CONTINUATION the
        // scheduler resumed, not which EVENT happened first. With the exit
        // callback delayed, a job that finished inside its ceiling gets
        // reported as a timeout — the exact class of untruth this tool exists
        // to prevent (ADR 018 clause 6).
        let guardian = Guardian(
            invocation: Invocation(executable: "/bin/sh",
                                   arguments: ["-c", "sleep 0.2; exit 0"]),
            workspace: nil, bound: ExecutionBound(total: .milliseconds(300)),
            mark: nil, channel: nil, delayingExitNotice: .milliseconds(400))

        let run = try await guardian.run()

        #expect(!run.reachedDeadline)
        #expect(run.exitStatus == 0)
    }
```

- [ ] **Step 2: Run it and watch it fail**

Expected: FAIL — `reachedDeadline` is true.

- [ ] **Step 3: Check the child before claiming a timeout**

```swift
        // The deadline woke. That says the clock passed, not that the child is
        // still running — so ask, rather than assume the race was ours.
        if let already = statusIfExited(pid) { return report(already) }
```

- [ ] **Step 4: Run everything and commit**

Run: `mcp__xcode__RunAllTests` → 419 passing.

```bash
git add -A && git commit -m "fix: a deadline that wakes checks before it claims

'First task-group result wins' decides which continuation the scheduler
resumed, not which event happened first. A worker finishing a microsecond
inside its ceiling could be reported timed_out — cowork stating something
untrue about work that was fine."
```

---

- [ ] **Milestone 8: A clean disconnect does not orphan workers**

**Delivered behaviour:** On clean stdio EOF, cowork stops accepting, durably claims every live dispatch `cancelled`, commands each guardian to contain, awaits settlement, and only then returns. A guardian that throws before reporting settles `failed` rather than stranding a record.

**Demo:** Start a dispatch through the binary, close the client's stdin, and `pgrep` finds no worker.

**Use-cases evidence:** new row `dispatch.lifecycle.a_clean_disconnect_leaves_nothing_running`.

**Files:**
- Modify: `Sources/cowork/main.swift`, `Sources/CoworkKit/Registry.swift`, `Sources/CoworkKit/Guardian.swift`

- [ ] **Step 1: Write the failing stranded-record test**

```swift
    @Test func `a guardian that cannot start still ends the dispatch`() async throws {
        // Without a top-level catch the throw escapes the unstructured task:
        // the record sits `running` forever, `wait` never returns, and `status`
        // reports live work that never existed (ADR 018 clause 1).
        let id = try await dispatcher.dispatch(task: "go", backend: "absent",
                                               workspace: .unconfined)
        _ = try await registry.wait(id, for: .seconds(5))

        #expect(try store.record(id)?.state == .failed)
    }
```

- [ ] **Step 2: Run it, watch it hang or fail, then wrap the guardian body**

Wrap the whole `launch` body; convert every pre-spawn, spawn, source-setup, I/O, wait and reap failure into an observation. `defer` unregisters the guardian and cancels each source exactly once.

- [ ] **Step 3: Write the failing shutdown test, then add the barrier**

```swift
    func shutdown() async {
        accepting = false
        for (id, guardian) in guardians {
            _ = claim(id, Verdict(state: .cancelled,
                                  diagnostics: ["cancelled.shutdown"],
                                  strength: .exitCodeOnly), with: nil)
            await guardian.terminate()
        }
    }
```

Call it from `main.swift` after `waitUntilCompleted()` and **await it** before returning.

- [ ] **Step 4: Run everything, demo, commit**

Run: `mcp__xcode__RunAllTests` → 421 passing, 13 `unimplemented()` remaining (all E5 / station scopes).

```bash
git add -A && git commit -m "feat: a clean disconnect claims and contains before it exits

An unstructured task retained by an actor outlives the HANDLER, not the
process. Returning from the stdio loop bypassed the guardian's kill and
drain entirely, orphaning workers on an ordinary disconnect — the same
failure mode as SIGKILL, which we do not claim to have solved.

Still knowingly non-conformant with ADR 022 clause 2: a dispatch does not
survive its client, because there is no station to own it. Stated in the
design rather than left to be discovered."
```

---

## Self-review

**Spec coverage.** Findings F1–F9 map to Milestones 1, 5, 3, 6, 2, 2, 8, 7, 8 respectively. The
five protocols map to Milestones 5, 3, 1/6, 2, 2. `wait` is Milestone 4. Non-conformance is stated in
Milestone 8's commit and in the design.

**Placeholders.** None: every step names a file, a command and its expected result.

**Type consistency.** `Registry.Claim`, `Registry.Launch`, `Registry.Order`, `Guardian.run()`,
`Guardian.terminate()`, `Guardian.launch(under:as:)`, `WorkerProcess.spawn` are used with the same
names and signatures in every milestone that references them.

**Known gap, carried deliberately.** `Milestone 3`'s claim relies on `DispatchRecords` staying
synchronous. If a future store needs to be async, the atomicity argument must move into the store as
a generation-checked compare-and-swap — the reviewer's alternative. Recorded here so the next person
does not silently make `settle` `async` and quietly reintroduce the split claim.
