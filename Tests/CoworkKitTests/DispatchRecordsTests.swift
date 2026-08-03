// `@testable` for one reason only: minting a DispatchID is internal, because
// nothing outside cowork may supply one. A test needs identifiers that name
// nothing, and weakening the initialiser to get them would give that power
// away to every caller.
@testable import CoworkKit
import Dispatch
import Foundation
import Testing

/// A dispatch has one ending, and it is the one that was written down first.
///
/// ADR 018 clause 5: the ending is committed from the current non-terminal
/// record, and once committed it is immutable — a later observation for an
/// already-terminal dispatch is discarded rather than applied. That rule is
/// what stops a cancellation, a deadline and a worker's own completion
/// arriving together from producing three endings, or two different ones.
///
/// Tested against the in-memory store. Whether a real filesystem keeps the
/// same promise is S6's subject.
@Suite
struct DispatchRecordsTests {
    private let records = InMemoryDispatchRecords()

    /// Written AND handed over — the state a dispatch is in when it can
    /// succeed. ADR 018's graph does not connect `queued` to `succeeded`: a
    /// dispatch nothing was handed cannot have finished cleanly.
    private func running(_ id: DispatchID = DispatchID()) throws -> DispatchID {
        let id = try write(id)
        try records.start(id)
        return id
    }

    private func write(_ id: DispatchID = DispatchID()) throws -> DispatchID {
        try records.write(DispatchRecord(id: id, backend: "helper", task: "work",
                                         workspace: nil))
        return id
    }

    private let succeeded = Verdict(state: .succeeded, strength: .exitCodeOnly)
    private let failed = Verdict(state: .failed, diagnostics: ["cli.exit", "exit=1"],
                                 strength: .exitCodeOnly)

    // MARK: A record starts running

    @Test func `a written record is queued`() throws {
        let id = try write()

        #expect(try records.record(id)?.state == .queued,
                "the record exists; nothing has the task yet")
    }

    @Test func `a record that was never written is not there`() throws {
        #expect(try records.record(DispatchID()) == nil,
                "an absent record reads as absent, never as an empty one")
    }

    // MARK: Settling — ADR 018 clause 5

    @Test func `settling makes the record terminal`() throws {
        let id = try running()

        try records.settle(id, as: succeeded)

        let settled = try #require(try records.record(id))
        #expect(settled.state == .succeeded)
        #expect(settled.state.isTerminal)
    }

    @Test func `settling keeps the verdict it was given`() throws {
        let id = try write()

        try records.settle(id, as: failed)

        #expect(try records.record(id)?.verdict == failed,
                "the diagnostics and the strength survive with the state")
    }

    @Test func `a second settle keeps the first ending`() throws {
        let id = try running()
        try records.settle(id, as: succeeded)

        try? records.settle(id, as: failed)

        #expect(try records.record(id)?.state == .succeeded,
                "once committed the ending is immutable — a later claim is discarded, not applied")
    }

    @Test func `a second settle reports the ending that already stood`() throws {
        let id = try running()
        try records.settle(id, as: succeeded)

        let refusal = #expect(throws: DispatchRecordRefusal.self) {
            try records.settle(id, as: failed)
        }

        #expect(refusal == .alreadyTerminal(id, state: .succeeded),
                "the second claimant is told what won, rather than that nothing happened")
    }

    @Test func `many settles racing produce exactly one ending`() throws {
        // What this test is worth, measured rather than assumed. Mutation
        // testing says:
        //
        //   · settle with no locking at all  → caught (the store corrupts and
        //     the process aborts)
        //   · check and commit in two separate lock acquisitions → NOT caught,
        //     even at 200 records × 8 real threads. The window is a couple of
        //     instructions wide and simply is not hit.
        //
        // So this is a smoke test for gross breakage, and the at-most-once
        // rule is guaranteed by CONSTRUCTION instead: `settle` reads the
        // record, checks terminality and writes the ending inside ONE lock
        // scope. Splitting that is the way this breaks, and only reading the
        // code catches it. Said plainly here so nobody mistakes a green run
        // for proof of atomicity.
        //
        // `concurrentPerform` rather than a task group because the cooperative
        // pool can run tasks one after another on a quiet machine — a race
        // test that never actually races proves even less than this one does.
        let verdicts: [Verdict] = [succeeded, failed,
                                   Verdict(state: .cancelled, strength: .exitCodeOnly),
                                   Verdict(state: .timedOut, strength: .exitCodeOnly)]

        for _ in 0..<200 {
            let id = try write()
            // Counted here rather than by the store: how many endings were
            // committed is a question a test asks, and instrumenting production
            // code to answer it would put test machinery in the product.
            let committed = Counter()

            DispatchQueue.concurrentPerform(iterations: 8) { claimant in
                do {
                    try records.settle(id, as: verdicts[claimant % verdicts.count])
                    committed.increment()
                } catch {
                    // Refused: another claimant already won, which is the rule
                    // working rather than a failure.
                }
            }

            #expect(try records.record(id)?.state.isTerminal == true)
            #expect(committed.value == 1,
                    "eight claimants, one ending — this is the whole point of the rule")
        }
    }

    @Test func `settling an unknown identifier is refused, not invented`() {
        let absent = DispatchID()

        let refusal = #expect(throws: DispatchRecordRefusal.self) {
            try records.settle(absent, as: succeeded)
        }

        #expect(refusal == .noSuchRecord(absent))
    }

    // MARK: What settling leaves alone

    @Test func `settling one dispatch leaves another untouched`() throws {
        let settling = try running()
        let other = try running()

        try records.settle(settling, as: succeeded)

        #expect(try records.record(other)?.state == .running,
                "untouched means exactly as it was left, not reset")
    }

    @Test func `settling does not disturb what the record already knew`() throws {
        let id = DispatchID()
        let grant = ResolvedWorkspace(path: "/canonical/granted",
                                      identity: FileIdentity(device: 1, inode: 2))
        try records.write(DispatchRecord(id: id, backend: "helper", task: "the task",
                                         workspace: grant))
        try records.start(id)

        try records.settle(id, as: succeeded)

        let settled = try #require(try records.record(id))
        #expect(settled.backend == "helper")
        #expect(settled.task == "the task")
        #expect(settled.workspace == grant)
    }

    // MARK: Only an ending settles, and only once

    @Test func `settling with a verdict that is not an ending is refused`() throws {
        let id = try write()

        let refusal = #expect(throws: DispatchRecordRefusal.self) {
            try records.settle(id, as: Verdict(state: .running, strength: .exitCodeOnly))
        }

        #expect(refusal == .notAnEnding(.running))
        #expect(try records.record(id)?.state == .queued,
                "nothing was settled, so the dispatch is still open to a real ending")
    }

    @Test func `writing over an identifier already in use is refused`() throws {
        let id = try running()
        try records.settle(id, as: succeeded)

        let refusal = #expect(throws: DispatchRecordRefusal.self) {
            try records.write(DispatchRecord(id: id, backend: "helper", task: "again",
                                             workspace: nil))
        }

        #expect(refusal == .identifierAlreadyUsed(id))
        #expect(try records.record(id)?.state == .succeeded,
                "an ending that already won cannot be erased by writing the record again")
    }
}

/// Counts successful settles from several threads at once.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}
