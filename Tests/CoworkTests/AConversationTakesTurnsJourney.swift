//: @use-case:session.a_caller_holds_a_conversation_with_a_live_worker
import Foundation
import Testing

/// The journey for `session.a_caller_holds_a_conversation_with_a_live_worker`.
///
/// The whole slice in one shape: a dispatch that stays alive between turns, a
/// caller that answers it by naming the turn it is answering, and a `finish`
/// that closes the conversation cleanly rather than killing it.
///
/// It drives the real binary because none of this is visible below the wire.
/// The pieces — an open descriptor, a turn counter, a state — can each be
/// perfectly correct while the session never happens: a unit test cannot see a
/// pipe that was closed one line too early, and closing stdin is exactly what
/// ends a turn-taking worker (the spike's finding B).
///
/// `wait` is the synchronisation point throughout. A live session reaches
/// `awaiting_input` asynchronously, so a `status` fired the instant `reply`
/// returned would legitimately catch `running` — and a journey that polled in a
/// tight loop would be testing its own timing rather than cowork's contract.
@Suite
struct AConversationTakesTurnsJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// Three turns and a clean close, in ONE session — because the process that
    /// opened the conversation is the one holding the worker's pipe.
    private func threeTurnsAndAClose() throws -> [Int: [String: Any]] {
        let environment = try stage.configured(stage.interactiveBackend(
            "chatty", running: try stage.script("chatty", echoingSessionWorker)))
        return try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("turn one"), "backend": "chatty",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": sessionPayload("turn two")]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 6, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 2,
                                "message": sessionPayload("turn three")]) },
            { replies in .call(id: 7, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 8, "dispatch_finish",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 3]) },
            { replies in .call(id: 9, "dispatch_status", ["id": dispatched(replies, at: 2)]) },
        ], environment: environment)
    }

    @Test func `a session opens alive, waiting for the caller, with turn one named`() throws {
        #expect(canaryIsAbsent)
        let replies = try threeTurnsAndAClose()

        let opened = try #require(replies[3]).text
        #expect(fact("state", in: opened) == "awaiting_input",
                "ADR 018 clause 1: a live worker between turns, never an ending. \(opened)")
        #expect(fact("awaiting-reply-to-turn", in: opened) == "1",
                "the initial task IS turn 1; no absent, zero or latest shortcut. \(opened)")
        #expect(canaryIsAbsent)
    }

    @Test func `each accepted reply mints exactly the next turn`() throws {
        let replies = try threeTurnsAndAClose()

        let second = try #require(replies[5]).text
        #expect(fact("awaiting-reply-to-turn", in: second) == "2",
                "one accepted reply, one new turn — monotonic, never reused. \(second)")

        let third = try #require(replies[7]).text
        #expect(fact("awaiting-reply-to-turn", in: third) == "3", "\(third)")
        #expect(fact("state", in: third) == "awaiting_input",
                "a turn ending is not a dispatch ending (ADR 018 clause 2). \(third)")
    }

    @Test func `finish from the awaited turn commits the session succeeded`() throws {
        let replies = try threeTurnsAndAClose()
        let closing = try #require(replies[8])
        let closed = try #require(replies[9]).text

        #expect(!closing.isError, "finish named the turn it was told to expect. \(closing.text)")
        #expect(fact("state", in: closed) == "succeeded",
                "closing the worker commits the successful last turn (ADR 018 clause 2). \(closed)")
        #expect(canaryIsAbsent)
    }

    @Test func `the worker was handed one whole frame per turn and no more`() throws {
        let replies = try threeTurnsAndAClose()

        // The worker echoes each frame it read. Three turns in, three frames
        // out: adjacent replies that merged would arrive as fewer, and a frame
        // split across writes would arrive as more.
        let closed = try #require(replies[9]).text
        let frames = framesEchoed(closed)
        #expect(frames.count == 3, "three turns were delivered as three messages. \(frames)")
        #expect(frames.first?.contains(sessionPayload("turn one")) == true,
                "turn 1 is the initial task, carried by the driver's own frame. \(frames)")
        #expect(frames.last?.contains(sessionPayload("turn three")) == true, "\(frames)")
    }

    @Test func `a one-shot dispatch never waits for a caller, so wait is unchanged for it`()
        throws {
        // `wait` is widened to return when the dispatch can make no further
        // progress WITHOUT THE CALLER — terminal states and `awaiting_input`
        // both satisfy it. That is the sentence, and the claim that makes it a
        // widening rather than a change is this one: a one-shot dispatch never
        // enters the state, so nothing shipped moves.
        //
        // It is written down because it was an argument. A build that woke
        // `wait` on any pause would return a `running` record to every existing
        // caller, and every one of them reads the answer as an ending.
        let environment = try stage.configured(stage.oneShotBackend(
            "brief", running: try stage.script("brief", """
            sleep 2
            printf 'SESSION JOURNEY: one shot, no turns\n'
            exit 0
            """)))
        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("no conversation here"), "backend": "brief",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
        ], environment: environment)

        let held = try #require(replies[3]).text
        #expect(fact("state", in: held) == "succeeded",
                "wait still holds for the ENDING of a dispatch nobody has to answer. \(held)")
        #expect(!states("awaiting-reply-to-turn", in: held),
                "a one-shot dispatch has no awaited turn to report. \(held)")
        #expect(fact("state", in: held) != "running",
                "and wait did not come back early on a mere pause. \(held)")
    }

    @Test func `the pipe stays open across turns and closes only at the end`() throws {
        // The spike's finding B: closing stdin is what ends a turn-taking
        // worker. If cowork closed it after the first write — as every one-shot
        // dispatch deliberately does — the worker would have seen EOF and left,
        // and turns two and three would have been written to nothing.
        let replies = try threeTurnsAndAClose()
        let closed = try #require(replies[9]).text

        #expect(framesEchoed(closed).count == 3,
                "a worker that saw EOF after turn 1 echoes exactly one frame. \(closed)")
        #expect(fact("verdict", in: closed)?.hasPrefix("succeeded") == true,
                "and it exited zero on the EOF finish gave it, rather than being killed")
    }
}
//: @use-case:end session.a_caller_holds_a_conversation_with_a_live_worker
