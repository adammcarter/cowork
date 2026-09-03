//: @use-case:session.every_timeout_names_the_bound_that_expired
import Foundation
import Testing

/// The journey for `session.every_timeout_names_the_bound_that_expired`.
///
/// Three deadlines, because there are three risks — and one timer paused and
/// resumed cannot express all three:
///
///     per-turn      runs during delivery and execution
///     input-wait    runs in awaiting_input — a human is slow, not a hang
///     total         absolute, runs throughout
///
/// `timed_out` has never meant "the worker computed too long". It means one
/// configured measured bound expired, and without saying WHICH the word claims
/// something it did not observe: a session that sat waiting for a person for
/// an hour would read exactly like a worker that wedged. `timeout-phase` does
/// the same job one level down, and settles that input delivery is a phase of
/// the per-turn limit rather than a fourth deadline wearing the same name.
@Suite
struct EachDeadlineNamesWhichOneExpiredJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// Open a session against a worker and a set of bounds, then hold for
    /// whatever ending arrives.
    ///
    /// **Two waits, not one**, and the second is the instrument (the design's
    /// v8). A worker that takes its first turn reaches `awaiting_input` in a
    /// fifth of a second, and `wait` returns there because it is the caller's
    /// turn — so one wait answers long before any bound could fire, and the
    /// `status` behind it would report the session alive and make the bound
    /// unobservable through the only tool that can see it. The second call
    /// BEGINS in `awaiting_input`, which is the clause that holds: the caller
    /// already has the turn and is asking what happens NEXT.
    ///
    /// A worker that never finishes its first turn never enters the state, so
    /// its first wait holds for the bound and its second returns the ending at
    /// once. One helper serves both, because both are asking one question.
    private func expiring(_ worker: String, named name: String,
                          bounds: [String: Int]) throws -> String {
        let environment = try stage.configured(stage.interactiveBackend(
            name, running: try stage.script(name, worker), bounds: bounds))
        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("turn one"), "backend": name,
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 40]) },
            { replies in .call(id: 4, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 40]) },
            { replies in .call(id: 5, "dispatch_status", ["id": dispatched(replies, at: 2)]) },
        ], environment: environment)
        return try #require(replies[5]).text
    }

    @Test func `a worker that never declares its turn times out in the execution phase`() throws {
        // The per-turn bound, expiring on the half of the turn where the worker
        // was actually working. Nothing about delivery went wrong.
        let ended = try expiring(silentSessionWorker, named: "silent",
                                 bounds: ["turn_seconds": 3, "input_wait_seconds": 120,
                                          "total_seconds": 120])

        #expect(fact("state", in: ended) == "timed_out", "\(ended)")
        #expect(fact("timeout-limit", in: ended) == "turn",
                "which of the three bounds was measured and exceeded. \(ended)")
        #expect(fact("timeout-phase", in: ended) == "worker_execution",
                "and which part of the turn it expired in. \(ended)")
    }

    @Test func `a session nobody answers times out on the input-wait bound`() throws {
        // A human is slow, not a hang. The whole reason this bound is separate
        // is that reporting it as the turn limit would say the worker overran
        // when the worker had finished and was waiting.
        let ended = try expiring(echoingSessionWorker, named: "patient",
                                 bounds: ["turn_seconds": 60, "input_wait_seconds": 3,
                                          "total_seconds": 120])

        #expect(fact("state", in: ended) == "timed_out", "\(ended)")
        #expect(fact("timeout-limit", in: ended) == "input_wait",
                "the provenance is what stops it claiming the worker was computing. \(ended)")
        #expect(fact("last-successful-turn", in: ended) == "1",
                "and the turn that really did succeed stays true evidence. \(ended)")
    }

    @Test func `the turn bound does not run while the session waits for a caller`() throws {
        // The sharp edge of having three bounds rather than one: a worker
        // sitting in `awaiting_input` is not working, so a turn bound shorter
        // than the wait must not end it. A build with one timer passes every
        // test above and fails this one.
        let environment = try stage.configured(stage.interactiveBackend(
            "unhurried", running: try stage.script("unhurried", echoingSessionWorker),
            bounds: ["turn_seconds": 2, "input_wait_seconds": 60, "total_seconds": 120]))
        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("turn one"), "backend": "unhurried",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            // Six seconds of thinking time, three times the turn bound.
            { _ in
                _ = usleep(6_000_000)
                return .call(id: 4, "dispatch_list", ["scope": "global"])
            },
            { replies in .call(id: 5, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": sessionPayload("turn two, well after the turn bound")]) },
            { replies in .call(id: 6, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
        ], environment: environment)

        let admitted = try #require(replies[5])
        let after = try #require(replies[6]).text
        #expect(!admitted.isError,
                "the session was still alive after three turn bounds of waiting. \(admitted.text)")
        #expect(fact("awaiting-reply-to-turn", in: after) == "2", "\(after)")
    }

    @Test func `a session that outlives its absolute ceiling names the total bound`() throws {
        // The bound a caller cannot extend. It runs throughout, so a
        // conversation cannot be kept alive indefinitely by continuing to
        // answer it — and the record says which ceiling it was.
        let ended = try expiring(echoingSessionWorker, named: "endless",
                                 bounds: ["turn_seconds": 60, "input_wait_seconds": 60,
                                          "total_seconds": 3])

        #expect(fact("state", in: ended) == "timed_out", "\(ended)")
        #expect(fact("timeout-limit", in: ended) == "total", "\(ended)")
        #expect(!states("timeout-phase", in: ended),
                "a phase belongs to the per-turn limit and to nothing else. \(ended)")
    }

    @Test func `a timeout record is never bare`() throws {
        // Round 5's finding, stated as the invariant it is: an optional
        // provenance field buried in diagnostics is insufficient, so the
        // presence of the state IMPLIES the presence of the cause.
        let ended = try expiring(silentSessionWorker, named: "silent",
                                 bounds: ["turn_seconds": 3, "input_wait_seconds": 120,
                                          "total_seconds": 120])

        #expect(fact("state", in: ended) == "timed_out", "\(ended)")
        #expect(states("timeout-limit", in: ended),
                "a bare timeout is invalid on the authoritative surface. \(ended)")
    }
}
//: @use-case:end session.every_timeout_names_the_bound_that_expired
