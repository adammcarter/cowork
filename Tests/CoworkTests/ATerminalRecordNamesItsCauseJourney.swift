//: @use-case:session.a_terminal_record_names_the_cause_that_produced_it
import Foundation
import Testing

/// The journey for `session.a_terminal_record_names_the_cause_that_produced_it`.
///
/// Round 5's closing finding, and the reason the design is buildable rather
/// than merely coherent: **a bare `timed_out` or a bare `cancelled` record is
/// invalid.** Two facts were wearing one word, resting on a field nobody is
/// required to read.
///
///     state: timed_out                 state: cancelled
///     timeout-limit: turn              cancellation-cause: input_delivery_fault
///     timeout-phase: input_delivery
///
/// The delivery fault is the sharp one. Nothing about the WORKER went wrong —
/// it is alive and it did its turn — only the channel to it broke. `failed`
/// would say the work failed when the work never got the message, and a
/// failure verdict inferred from a closed pipe is cowork stating something it
/// did not establish.
@Suite
struct ATerminalRecordNamesItsCauseJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    // MARK: A channel that broke on its own

    /// A worker that finishes turn 1 honestly, then shuts its own stdin and
    /// stays alive. It closes rather than exits on purpose: a worker that
    /// exited would let the reaper claim the ending first, and the mapping
    /// under test is the one where the worker never lost.
    private func replyingToADeafWorker() throws -> [Int: [String: Any]] {
        let environment = try stage.configured(stage.interactiveBackend(
            "deaf", running: try stage.script("deaf", deafSessionWorker)))
        return try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("turn one"), "backend": "deaf",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": sessionPayload("into a channel that has gone")]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 30]) },
        ], environment: environment)
    }

    @Test func `a broken input channel ends the session cancelled, naming the fault`() throws {
        let replies = try replyingToADeafWorker()
        let ended = try #require(replies[5]).text

        #expect(fact("state", in: ended) == "cancelled",
                "cowork's own ending: it claims, then it contains. \(ended)")
        #expect(fact("cancellation-cause", in: ended) == "input_delivery_fault",
                "the closed cause, required — the word is not doing the work alone. \(ended)")
    }

    @Test func `a closed pipe is never read as the worker having failed`() throws {
        let replies = try replyingToADeafWorker()
        let ended = try #require(replies[5]).text

        // The positive first. Three `!=` assertions on their own are all
        // satisfied by a build that never notices EPIPE at all and leaves the
        // session running for ever — which is a worse failure than the one they
        // exist to catch, and they would call it a pass.
        #expect(fact("state", in: ended) == "cancelled",
                "the fault was noticed and claimed at all. \(ended)")
        #expect(fact("state", in: ended) != "failed",
                "the work never got the message; it did not fail. \(ended)")
        #expect(fact("verdict", in: ended)?.hasPrefix("failed") != true,
                "no failure verdict is inferred from EPIPE. \(ended)")
    }

    @Test func `the transfer that broke says so, and stays visible`() throws {
        let replies = try replyingToADeafWorker()
        let ended = try #require(replies[5]).text

        #expect(fact("input-transfer", in: ended) == "fault",
                "settlement rides with the terminal claim rather than vanishing. \(ended)")
        #expect(fact("current-turn", in: ended) == "2",
                "and the turn whose transfer faulted is still identifiable. \(ended)")
    }

    @Test func `what the worker already said is kept`() throws {
        // The conversation really did happen up to the point the channel broke.
        // A terminal cancellation does not reach back and rewrite it.
        let replies = try replyingToADeafWorker()
        let ended = try #require(replies[5]).text

        #expect(framesEchoed(ended).contains { $0.contains(sessionPayload("turn one")) },
                "output captured before the fault remains available. \(ended)")
        #expect(fact("last-successful-turn", in: ended) == "1",
                "and the last turn that really succeeded is true evidence. \(ended)")
    }

    // MARK: An ending the caller asked for

    @Test func `cancelling a waiting session names the caller as the cause`() throws {
        // The shipped path, under the new rule. `cancelled` has never meant
        // only "somebody asked for it" — owner loss and shutdown reach it too —
        // so the cause is what stops it reading that way, and it is required
        // on every cancellation rather than on the new one alone.
        let environment = try stage.configured(stage.interactiveBackend(
            "stoppable", running: try stage.script("stoppable", echoingSessionWorker)))
        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("turn one"), "backend": "stoppable",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_cancel", ["id": dispatched(replies, at: 2)]) },
        ], environment: environment)

        let stopped = try #require(replies[4]).text
        #expect(fact("state", in: stopped) == "cancelled", "\(stopped)")
        #expect(fact("cancellation-cause", in: stopped) == "caller_requested",
                "a bare cancellation record is invalid, including this one. \(stopped)")
    }

    @Test func `cancel needs no expected turn`() throws {
        // Cancel targets whatever current work exists. Making it name a turn
        // would mean a caller has to be up to date with a conversation before
        // it is allowed to stop it — which is exactly backwards.
        let environment = try stage.configured(stage.interactiveBackend(
            "stoppable", running: try stage.script("stoppable", echoingSessionWorker)))
        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("turn one"), "backend": "stoppable",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": sessionPayload("turn two")]) },
            { replies in .call(id: 5, "dispatch_cancel", ["id": dispatched(replies, at: 2)]) },
        ], environment: environment)

        let stopped = try #require(replies[5])
        #expect(!stopped.isError, "cancel is unconditional. \(stopped.text)")
        #expect(fact("state", in: stopped.text) == "cancelled", "\(stopped.text)")
        #expect(states("cancellation-cause", in: stopped.text),
                "with a cause, whichever claimant won. \(stopped.text)")
    }
}
//: @use-case:end session.a_terminal_record_names_the_cause_that_produced_it
