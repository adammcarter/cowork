//: @use-case:dispatch.standing.an_interactive_session_keeps_its_rules_until_the_session_settles
import Foundation
import Testing

/// The journey for
/// `dispatch.standing.an_interactive_session_keeps_its_rules_until_the_session_settles`.
///
/// **This is the one place in this build where "every turn" is literally
/// reachable.** The `standing` argument exists for prose a worker sees on every
/// turn rather than only the first; a one-shot dispatch has exactly one turn, so
/// every CLI journey beside this one proves the mechanism and not the promise.
/// A live session has turns, and this is where the promise can be measured.
///
/// ```
///   dispatch(interactive: true, standing: …)
///        │
///        ├── turn 1   the worker reads the carrier    ← the rules are there
///        │  reply
///        ├── turn 2   and reads it again              ← STILL there
///        │  finish
///        └── settled  the carrier is gone, and the record says how
/// ```
///
/// **It needs no special rule, and that is the point.** The carrier lives until
/// the dispatch settles; an interactive session settles at `finish` or `cancel`;
/// so the file simply lives for the session. A build that tied the carrier's
/// life to the first turn, or to the first read, would pass every one-shot
/// journey in this slice and leave turn 2 reading nothing.
///
/// The worker records what it found PER TURN rather than appending to one log:
/// "the rules were there on turn 2" and "the rules were there twice on turn 1"
/// are different facts, and one file cannot tell them apart.
@Suite
struct StandingLivesForTheWholeSessionJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private let sessionRules = "SESSION RULES — \(standingSentinel) — for every turn, not the first\n"

    private func configured() throws -> [String: String] {
        try stage.configured(stage.interactiveStandingBackend(
            "chatty", running: try stage.standingSessionWorker("talker")))
    }

    /// Two turns and a clean close, in ONE session — because the process holding
    /// the worker's pipe is the only one that can take a turn.
    private func twoTurnsAndAFinish() throws -> [Int: [String: Any]] {
        try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("turn one"), "backend": "chatty",
                          "workspace": NSNull(), "interactive": true,
                          "standing": sessionRules]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": sessionPayload("turn two")]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 6, "dispatch_finish",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 2]) },
            { replies in .call(id: 7, "dispatch_status", ["id": dispatched(replies, at: 2)]) },
        ], environment: try configured())
    }

    @Test func `accepts standing prose for an interactive dispatch at all`() throws {
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
        let replies = try twoTurnsAndAFinish()

        let opened = try #require(replies[2])
        #expect(!opened.isError, """
            an interactive dispatch was refused standing prose. There is no rule against the \
            pair — the carrier lives until the dispatch settles, and a session settles at \
            `finish` — so a refusal here is cowork inventing a restriction: \(opened.text)
            """)
        #expect(!stage.witness("talker").carrier.isEmpty, """
            the session worker was never told where its rules are: \(stage.witness("talker").argv)
            """)

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `keeps the rules readable on the second turn as well as the first`() throws {
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
        let replies = try twoTurnsAndAFinish()
        #expect(replies[4]?.isError == false,
                "the second turn never happened: \(replies[4]?.text ?? "no reply")")

        let wanted = Data(sessionRules.utf8)
        #expect(stage.readOnTurn(1, by: "talker") == wanted, """
            the worker could not read its rules on turn 1: \
            \(stage.readOnTurn(1, by: "talker")
                .map { String(decoding: $0, as: UTF8.self) } ?? "nothing was written down")
            """)
        #expect(stage.readOnTurn(2, by: "talker") == wanted, """
            the rules were there on turn 1 and gone by turn 2. Standing prose the worker sees \
            only on the first turn is exactly what this argument exists not to be, and a \
            session is the one shape in this build where the difference is visible: \
            \(stage.readOnTurn(2, by: "talker")
                .map { String(decoding: $0, as: UTF8.self) } ?? "nothing was written down")
            """)

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `takes the carrier away when the session settles, and says that it did`() throws {
        // The settlement rule, and the reason this pairing needs no special
        // case: `finish` is where an interactive dispatch settles, so it is
        // where the carrier goes — not at the end of a turn, and not when the
        // worker stops reading.
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
        let replies = try twoTurnsAndAFinish()

        let carrier = stage.witness("talker").carrier
        #expect(!carrier.isEmpty, "the worker was handed no path, so nothing here is measured")
        #expect(replies[6]?.isError == false,
                "the session never closed: \(replies[6]?.text ?? "no reply")")

        #expect(!FileManager.default.fileExists(atPath: carrier), """
            the session has settled and the caller's prose is still on disk at `\(carrier)`
            """)
        let closed = try #require(replies[7]).text
        #expect(closed.contains("standing.cleanup=removed"), """
            and the removal is not recorded as something cowork observed: \(closed)
            """)

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }
}
//: @use-case:end dispatch.standing.an_interactive_session_keeps_its_rules_until_the_session_settles
