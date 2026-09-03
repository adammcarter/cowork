//: @use-case:session.a_worker_that_stops_reading_never_blocks_the_station
import Foundation
import Testing

/// The journey for `session.a_worker_that_stops_reading_never_blocks_the_station`.
///
/// This was written off as untestable without concurrency, and that was wrong
/// in an instructive way: **the harness being sequential is the instrument, not
/// the obstacle.**
///
/// The fixture is one deterministic fact. A pipe holds 64 KiB. The worker takes
/// turn 1 honestly, declares it, and then stops reading while holding its input
/// open. A reply larger than the buffer therefore CANNOT complete — the write
/// is blocked in the kernel, guaranteed, with no sleep and no timing luck.
///
/// From there the sequential client proves what a concurrent one would have had
/// to race for:
///
/// ```
///   reply must RETURN            or the client cannot send the next request
///        │                       at all, and the per-request deadline fires
///        ▼
///   so the writer is NOT on the station's ordering point
///        │
///        ▼
///   and cancel is still admitted while that write is stuck
/// ```
///
/// A build whose writer sat on the station actor fails the very first
/// assertion, because a worker that stopped reading would hold the ordering
/// point and `reply` would never come back.
///
/// Every test here leaves through the front door, so cowork's own departure
/// stops the worker it was holding — and the worker records its process group
/// besides, because a blocked `sh` per test is a real hazard and not a
/// theoretical one.
@Suite
struct AFullPipeNeverBlocksTheStationJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// A reply several times the pipe buffer. Nothing about this is a bound
    /// test — it is small enough to be an ordinary message and large enough
    /// that the kernel cannot take it in one go.
    private var moreThanAPipeHolds: String {
        sessionPayload(String(repeating: "stuck ", count: 40_000))
    }

    private func aWorkerThatStoppedReading(
        _ name: String, bounds: [String: Int] = [:]
    ) throws -> (environment: [String: String], pids: String) {
        let pids = stage.path("\(name)-pids")
        let environment = try stage.configured(stage.interactiveBackend(
            name, running: try stage.script(name, stubbornSessionWorker(recording: pids)),
            bounds: bounds))
        return (environment, pids)
    }

    @Test func `a reply into a full pipe is admitted and the station keeps answering`() throws {
        let fixture = try aWorkerThatStoppedReading("stubborn")
        let message = moreThanAPipeHolds
        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("turn one"), "backend": "stubborn",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": message]) },
            // Sent only because the reply above came back. That ordering is the
            // whole proof: a blocking writer on the ordering point would still
            // be inside `reply` right now.
            { replies in .call(id: 5, "dispatch_status", ["id": dispatched(replies, at: 2)]) },
            { _ in .call(id: 6, "dispatch_list", ["scope": "global"]) },
        ], environment: fixture.environment)
        defer { stopSurvivors(processesRecorded(in: fixture.pids)) }

        let admitted = try #require(replies[4], "reply never returned, so the station was held")
        #expect(!admitted.isError, "\(admitted.text)")
        #expect(fact("reply-admission", in: admitted.text) == "committed",
                "admitted while the transfer is provably still stuck. \(admitted.text)")
        #expect(fact("input-transfer", in: admitted.text) == "pending",
                "and honest about it: nothing was delivered. \(admitted.text)")

        // Two more requests answered, from the same station, with the write
        // still blocked in the kernel.
        let observed = try #require(replies[5], "the station stopped answering after the reply").text
        #expect(fact("current-turn", in: observed) == "2", "\(observed)")
        #expect(ListedPage(try #require(replies[6])).rows.count == 1,
                "an unrelated tool is unaffected by one wedged worker")
    }

    @Test func `cancel is admitted while a transfer is stuck, and stops it`() throws {
        let fixture = try aWorkerThatStoppedReading("cancellable")
        let message = moreThanAPipeHolds
        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("turn one"), "backend": "cancellable",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": message]) },
            { replies in .call(id: 5, "dispatch_cancel", ["id": dispatched(replies, at: 2)]) },
        ], environment: fixture.environment)
        defer { stopSurvivors(processesRecorded(in: fixture.pids)) }

        let stopped = try #require(replies[5], "cancel was never admitted")
        #expect(!stopped.isError, "\(stopped.text)")
        #expect(fact("state", in: stopped.text) == "cancelled",
                "the caller's ending won the race against a stuck write. \(stopped.text)")
        #expect(fact("cancellation-cause", in: stopped.text) == "caller_requested",
                "and it is the caller's, not the transfer's. \(stopped.text)")
        // `uncertain` exactly, and not merely "not complete". A write cowork
        // abandoned mid-kernel is one nobody observed the end of, so `complete`
        // vouches for a delivery nobody saw — but `pending` is just as wrong,
        // and a `!=` check lets it straight through: it says a message is still
        // on its way to a worker that was killed seconds ago, and nothing is
        // ever coming back to correct it.
        #expect(fact("input-transfer", in: stopped.text) == "uncertain",
                "an abandoned transfer is unaccounted for, and says so. \(stopped.text)")
    }

    @Test func `a delivery nobody drains expires in the input-delivery phase`() throws {
        // The bound doing the job the design gave it, on the half of the turn
        // where nothing was computing. `timeout-phase` is what stops this
        // record claiming the worker overran — the worker had already finished
        // its turn and said so.
        let fixture = try aWorkerThatStoppedReading(
            "impatient", bounds: ["turn_seconds": 3, "input_wait_seconds": 120,
                                  "total_seconds": 120])
        let message = moreThanAPipeHolds
        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("turn one"), "backend": "impatient",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": message]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 30]) },
        ], environment: fixture.environment)
        defer { stopSurvivors(processesRecorded(in: fixture.pids)) }

        let ended = try #require(replies[5]).text
        #expect(fact("state", in: ended) == "timed_out", "\(ended)")
        #expect(fact("timeout-limit", in: ended) == "turn",
                "input delivery is a phase of the per-turn bound, not a fourth one. \(ended)")
        #expect(fact("timeout-phase", in: ended) == "input_delivery",
                "and the phase says which half of the turn ran out. \(ended)")
        #expect(fact("last-successful-turn", in: ended) == "1",
                "the turn that really did succeed stays true evidence. \(ended)")
    }
}
//: @use-case:end session.a_worker_that_stops_reading_never_blocks_the_station
