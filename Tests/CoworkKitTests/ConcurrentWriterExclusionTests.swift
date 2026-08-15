@testable import CoworkKit
import Foundation
import Testing

/// Whether two writers INSIDE one process can both win one ending.
///
/// `RecordExclusionTests` proves the cross-PROCESS half, with a foreign
/// `python3` holding the advisory lock. This is the other half, and until now
/// nothing reached it: every mutation in the product goes through
/// `public actor Registry`, whose executor serialised the store's callers before
/// they ever arrived. The exclusion in `FileSystemDispatchRecords` was therefore
/// load-bearing only in theory — no in-process test could tell a store that
/// excludes from one that does not, because no two in-process callers were ever
/// inside it at once.
///
/// That is exactly the cover the actor was providing, and it is what moving the
/// filesystem work off the actor's executor takes away. ADR 021 clause 7
/// requires the read-modify-write be SERIALISED; it does not require the
/// actor's thread be the thing serialising it. This suite pins the difference,
/// so a change that keeps the words of clause 7 while losing its substance
/// cannot pass.
///
/// The race is not hoped for. Writer A parks INSIDE its own critical section —
/// at `.stagedRecord`, before the rename that would make its ending visible —
/// and only then is B released. So B always reads while A is mid-write. A store
/// that excludes makes B wait; one that does not lets B read the generation A
/// is in the middle of replacing, and both install an ending over it.
//: @use-case:dispatch.durability.two_writers_in_one_process_still_produce_one_ending
@Suite
struct ConcurrentWriterExclusionTests {
    private let root: URL
    private let id = DispatchID(value: "d_INPROCESS")

    init() {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("inprocess-exclusion-\(UUID().uuidString)")
    }

    /// How the two claimants finished. Counting `committed` is the whole
    /// verdict: two of them is two writers each told they won one ending, which
    /// is ADR 018 clause 5 failing.
    private struct Endings {
        let committed: Int
        let refused: Int
    }

    /// Run A and B against one store with the window held open, and report what
    /// each was told.
    ///
    /// `patience` bounds only the CORRECT path, where B is parked on the lock
    /// and will never signal; it is a ceiling on how long this test takes and
    /// never part of what it concludes. On the broken path B signals and A wakes
    /// at once — and even if it did not, B still installs its second ending and
    /// is still counted. The verdict is derived from what the store returned,
    /// never from a clock.
    private func race(locking: Locking, patience: Duration) throws -> Endings {
        let released = DispatchSemaphore(value: 0)
        let secondFinished = DispatchSemaphore(value: 0)
        let armed = Armed()

        let store = try FileSystemDispatchRecords(
            root: root, locking: locking,
            observingBarriers: { barrier in
                // The FIRST staged-record barrier is A's, because B has not
                // been released yet and nothing else writes to this root.
                guard barrier == .stagedRecord, armed.fireOnce() else { return }
                released.signal()
                _ = secondFinished.wait(
                    timeout: .now() + .milliseconds(patience.milliseconds))
            })

        _ = try store.write(DispatchRecord(id: id, backend: "b", task: "t", workspace: nil))
        _ = try store.start(id)

        let outcomes = Outcomes()
        let bothDone = DispatchSemaphore(value: 0)

        Thread {
            outcomes.record { try store.settle(self.id, as: callerCancelled, with: nil) }
            bothDone.signal()
        }.start()

        Thread {
            released.wait()
            // A DIFFERENT ending from A's on purpose: if both were to commit,
            // the record would not merely have been written twice — it would
            // disagree with itself about why the dispatch stopped.
            outcomes.record { try store.settle(self.id, as: ranOutOfTime, with: nil) }
            secondFinished.signal()
            bothDone.signal()
        }.start()

        for _ in 0..<2 { bothDone.wait() }
        return Endings(committed: outcomes.committed, refused: outcomes.refused)
    }

    @Test func `two writers racing one ending inside one process produce exactly one`() throws {
        let endings = try race(locking: .advisory, patience: .milliseconds(500))

        #expect(endings.committed == 1, """
            two claimants were inside one record's read-modify-write at once and \
            \(endings.committed) were told they won. Exactly one ending may \
            commit (ADR 018 clause 5); the store's per-dispatch lock is what \
            makes that true once the actor is no longer serialising its callers.
            """)
        #expect(endings.refused == 1,
                "the claimant that lost must be refused by name, not silently dropped")
    }

    @Test func `without the store's lock both in-process claimants win`() throws {
        // The control, and the reason the test above is not passing for some
        // unrelated reason. It runs the identical scenario against a store that
        // takes no lock at all — and that is not a hypothetical build: it is
        // precisely what the product would become if the serialisation were
        // left to an executor that no longer serialises these callers.
        let endings = try race(locking: .none, patience: .seconds(3))

        #expect(endings.committed == 2, """
            this is the defect the lock exists to refuse: with no exclusion both \
            claimants read one generation and both installed an ending over it, \
            and both were told they won.
            """)
    }
}

/// One-shot arming for the barrier observer, which fires on several threads.
private final class Armed: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false

    func fireOnce() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if fired { return false }
        fired = true
        return true
    }
}

/// What the two claimants were told, tallied under a lock because they report
/// from two threads.
private final class Outcomes: @unchecked Sendable {
    private let lock = NSLock()
    private var committedCount = 0
    private var refusedCount = 0

    func record(_ attempt: () throws -> Durability) {
        let outcome = Result { try attempt() }
        lock.lock()
        defer { lock.unlock() }
        switch outcome {
        case .success(.committed): committedCount += 1
        // An install that landed but could not be proven durable is still an
        // ending this claimant was told it won, so it counts as one. Reading it
        // as anything else would let a store that lost exclusion hide behind a
        // flush that also failed.
        case .success(.installedButNotFlushed): committedCount += 1
        case .success(.notCommitted): refusedCount += 1
        case .failure: refusedCount += 1
        }
    }

    var committed: Int {
        lock.lock()
        defer { lock.unlock() }
        return committedCount
    }

    var refused: Int {
        lock.lock()
        defer { lock.unlock() }
        return refusedCount
    }
}

private extension Duration {
    var milliseconds: Int {
        Int(components.seconds * 1000 + components.attoseconds / 1_000_000_000_000_000)
    }
}
//: @use-case:end dispatch.durability.two_writers_in_one_process_still_produce_one_ending
