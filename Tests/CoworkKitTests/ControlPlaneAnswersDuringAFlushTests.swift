@testable import CoworkKit
import Foundation
import Testing

/// Whether one dispatch's device flush stops the whole control plane.
///
/// Every record write issues three `F_FULLFSYNC` barriers, and a barrier is a
/// whole-device cache flush: it returns when the drive says so and not before.
/// Run on `Registry`'s own executor, that held the actor for the duration, so
/// `status`, `list` and `wait` for dispatches with nothing to do with the one
/// being written queued behind another dispatch's drive.
///
/// **The verdict here is an ORDER, not a duration.** A stopwatch would only say
/// the control plane was slow, which is a fact about this machine's load; what
/// is actually in question is whether one call can answer at all while another
/// is inside a flush. So the flush is held open, a reader is asked in the
/// middle of it, and the events are compared: answering while the flush is
/// still parked is the property, and it either happened or it did not.
///
/// If the write ran on the actor, the reader could not be served until the
/// flush finished — and the flush is waiting for the reader — so the events
/// would arrive in the opposite order. Nothing about the timing of this machine
/// changes which of the two orders is produced.
@Suite
struct ControlPlaneAnswersDuringAFlushTests {
    private let root: URL

    init() {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("control-plane-\(UUID().uuidString)")
    }

    @Test func `an unrelated status answers while another dispatch is inside a flush`() async throws {
        let events = OrderedEvents()
        let parked = DispatchSemaphore(value: 0)
        let readerAnswered = DispatchSemaphore(value: 0)
        let arming = Arming()

        let records = try FileSystemDispatchRecords(
            root: root,
            observingBarriers: { _ in
                // Only the write this test parks. Everything admitted before
                // arming — including the unrelated dispatch being read — flushes
                // normally, or there would be nothing on disk to read.
                guard arming.fireOnce() else { return }
                events.record("flush-parked")
                parked.signal()
                // Bounded so a regression FAILS rather than hanging the suite.
                // On the passing path the reader always signals first, so this
                // wait returns immediately and the ceiling is never reached.
                _ = readerAnswered.wait(timeout: .now() + .seconds(5))
                events.record("flush-released")
            })

        let registry = Registry(records: records, owner: Epoch(value: "epoch-control-plane"))

        // The unrelated dispatch: admitted, flushed and finished with before
        // anything is held open. Reading THIS is what must not wait on the
        // other one's drive.
        let unrelated = DispatchID(value: "d_UNRELATED")
        _ = try await registry.admit(
            DispatchRecord(id: unrelated, backend: "b", task: "t", workspace: nil))

        arming.arm()
        let writing = Task {
            try await registry.admit(
                DispatchRecord(id: DispatchID(value: "d_FLUSHING"),
                               backend: "b", task: "t", workspace: nil))
        }

        // Awaited rather than waited on: blocking a cooperative thread here
        // would starve the very executor whose freedom is in question, and
        // manufacture either verdict.
        await withCheckedContinuation { resuming in
            DispatchQueue.global().async {
                parked.wait()
                resuming.resume()
            }
        }
        // The actor is now the only thing that could refuse to answer: a write
        // is inside a device barrier and will not leave it until this returns.
        let seen = try await registry.record(unrelated)
        events.record("status-answered")
        readerAnswered.signal()
        _ = try await writing.value

        #expect(seen?.id == unrelated,
                "the unrelated dispatch's record is what the reader was asked for")
        #expect(events.recorded == ["flush-parked", "status-answered", "flush-released"], """
            a reader was asked for an unrelated dispatch while another dispatch \
            was inside a device barrier, and it had to answer before that \
            barrier was let go. Got \(events.recorded) — "status-answered" after \
            "flush-released" means the flush is running on the actor's executor \
            and the whole control plane is waiting for a drive.
            """)
    }
}

/// One-shot arming, held until the test says the interesting write is next.
private final class Arming: @unchecked Sendable {
    private let lock = NSLock()
    private var armed = false
    private var fired = false

    func arm() {
        lock.lock()
        defer { lock.unlock() }
        armed = true
    }

    func fireOnce() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard armed, !fired else { return false }
        fired = true
        return true
    }
}

/// What happened, in the order it happened, across the several threads that
/// report it.
private final class OrderedEvents: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [String] = []

    func record(_ event: String) {
        lock.lock()
        defer { lock.unlock() }
        events.append(event)
    }

    var recorded: [String] {
        lock.lock()
        defer { lock.unlock() }
        return events
    }
}
