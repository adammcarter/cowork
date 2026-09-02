@testable import CoworkKit
import Foundation
import Testing

/// One worker, one owner, one reap.
///
/// The pid-reuse defence works only because a single scope runs the whole
/// sequence in order: observe without reaping, kill the group while the zombie
/// still reserves its number, then reap. Split those between two components and
/// the identifier can be freed before the last signal, which then lands on
/// whatever process was given it next.
///
/// An actor alone does not achieve this. Actors are re-entrant at their OWN
/// suspension points, so `terminate()` awaiting a grace period lets `run()`
/// resume and walk toward reaping underneath it. What holds the invariant is
/// the phase machine, and that is what these tests drive.
@Suite
struct GuardianPhaseTests {

    private func guardian(_ control: RecordingProcessControl,
                          _ events: RecordingProcessEventSource,
                          bound: ExecutionBound = .unbounded) -> Guardian {
        Guardian(invocation: Invocation(executable: "/bin/sh", arguments: ["-c", "exit 0"]),
                 workspace: nil, bound: bound, mark: nil, channel: nil,
                 control: control, events: events)
    }

    // MARK: The sequence, asserted positively

    @Test func `kills the group while the leader still reserves its number`() async throws {
        // The test the design promised and an earlier plan never wrote. Its
        // point is the POSITIVE sequence: a bare "no signal after the reap"
        // assertion is satisfied by an implementation that never signals at
        // all, which would defend nothing while looking rigorous.
        let control = RecordingProcessControl()
        let events = RecordingProcessEventSource()
        control.willReuseIdentifierAfterReaping()
        let worker = guardian(control, events)

        try await worker.start()
        let identity = try #require(await worker.identity)
        events.release()                              // the child exits
        _ = await worker.terminate(.cancelled)

        #expect(control.calls.contains(.spawn))
        // Status BEFORE any reap: the zombie is what keeps the group id
        // reserved, so learning the outcome must not consume it.
        let statusIndex = try #require(control.calls.firstIndex(of: .statusWithoutReaping))
        let reapIndex = try #require(control.calls.firstIndex(of: .reap))
        #expect(statusIndex < reapIndex)

        let signalIndex = try #require(control.calls.lastIndex { if case .signalGroup = $0 { true } else { false } })
        #expect(signalIndex < reapIndex, "the group goes while the identifier is still ours")
        #expect(control.calls.filter { $0 == .reap }.count == 1, "exactly one path reaps")
        #expect(!control.signalledAfterReaping)
        #expect(control.groupOwner(of: identity.group) == .aStranger,
                "the number really was handed on, so the ordering above was load-bearing")
    }

    @Test func `a late termination request signals nothing at all`() async throws {
        // Cancel arriving after everything is already over. The wrong
        // implementation re-runs its kill unconditionally — and by then the
        // number belongs to somebody else.
        let control = RecordingProcessControl()
        let events = RecordingProcessEventSource()
        control.willReuseIdentifierAfterReaping()
        let worker = guardian(control, events)

        try await worker.start()
        events.release()
        _ = await worker.terminate(.cancelled)
        let settled = control.calls.count

        _ = await worker.terminate(.cancelled)

        #expect(control.calls.count == settled, "a reaped worker is not signalled again")
        #expect(!control.signalledAfterReaping)
    }

    // MARK: Re-entrancy, which the actor does not solve by itself

    @Test func `an exit arriving mid-termination does not produce a second reap`() async throws {
        // `terminate()` suspends across its grace period. An actor is re-entrant
        // there, so `run()` can resume on the exit event and head for the reap
        // while termination is still in flight. Without a phase machine both
        // paths reap: the first frees the identifier and the second either
        // fails or hits a stranger.
        let control = RecordingProcessControl()
        let events = RecordingProcessEventSource()
        let worker = guardian(control, events, bound: ExecutionBound(total: .seconds(30),
                                                                    grace: .milliseconds(300)))
        try await worker.start()

        async let terminated: Void = { _ = await worker.terminate(.cancelled) }()
        try await Task.sleep(for: .milliseconds(50))   // inside the grace period
        events.release()                               // the exit lands underneath it
        await terminated

        #expect(control.calls.filter { $0 == .reap }.count == 1)
        #expect(!control.signalledAfterReaping)
    }

    // MARK: Which event happened, not which continuation ran

    @Test func `a worker that finished inside its ceiling is not called timed out`() async throws {
        // The correction a review round forced. "First task-group result wins"
        // answers which CONTINUATION the scheduler resumed, not which EVENT
        // occurred — so with the exit notice delayed, a worker that finished in
        // time gets reported as a timeout. That is cowork stating something
        // untrue about work that was fine.
        let control = RecordingProcessControl()
        let events = RecordingProcessEventSource()
        let worker = guardian(control, events, bound: ExecutionBound(total: .milliseconds(300)))
        try await worker.start()

        // The child is already gone; only the NOTICE is late.
        control.markExited(control.lastSpawned, status: 0)
        events.withhold()
        try await Task.sleep(for: .milliseconds(400))  // the ceiling passes

        let outcome = await worker.settled()

        #expect(!outcome.reachedDeadline,
                "the deadline woke, looked, and found the child already gone")
        #expect(outcome.exitStatus == 0)
    }

    @Test func `a worker still running at its ceiling is called timed out`() async throws {
        // The other direction, and the reason the check above cannot simply
        // prefer any eventually-observed exit: work that genuinely overran must
        // still be reported as having overrun.
        let control = RecordingProcessControl()
        let events = RecordingProcessEventSource()
        let worker = guardian(control, events, bound: ExecutionBound(total: .milliseconds(200),
                                                                    grace: .milliseconds(100)))
        try await worker.start()

        let outcome = await worker.settled()

        #expect(outcome.reachedDeadline)
        #expect(control.calls.contains { if case .signalGroup = $0 { true } else { false } },
                "and it was actually stopped, not merely relabelled")
    }

    // MARK: Nothing starts once an ending has won

    @Test func `a claim that wins before the spawn prevents it`() async throws {
        // The honest half of the launch contract. Once a terminal claim exists
        // BEFORE the spawn syscall, the guardian must never make it — and for a
        // backend that carries its task in argv, spawning IS disclosure, so
        // there is nothing a later kill could take back.
        let control = RecordingProcessControl()
        let events = RecordingProcessEventSource()
        let worker = guardian(control, events)

        await worker.preventLaunch(.cancelled)
        try? await worker.start()

        #expect(control.calls.isEmpty, "no spawn, and therefore no task disclosed")
        #expect(await worker.identity == nil)
    }
}
