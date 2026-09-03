//: @use-case:session.a_request_naming_the_wrong_turn_changes_nothing
import Foundation
import Testing

/// The journey for `session.a_request_naming_the_wrong_turn_changes_nothing`.
///
/// State gating is not enough, and this is the race that proves it. A delayed
/// `reply` can arrive after another caller has completed a whole turn and the
/// session has returned to `awaiting_input`: the state check passes, and the
/// message lands in a conversation that moved on twice.
///
///     caller A                     session                    caller B
///     ────────                     ───────                    ────────
///     observes turn 1              awaiting_input(1)
///     … slow …                                                reply → turn 2
///                                  awaiting_input(3)
///     reply "…"        ─────────▶  state says OK ✓ and it is still wrong
///
/// So every refusal here is also a claim about ORDER: refused BEFORE
/// persistence and before delivery, because a claim already written down is a
/// turn somebody has to unwind, and a byte already released is one nobody can
/// recall. The worker's own echo is what proves nothing was released.
@Suite
struct AStaleTurnChangesNothingJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private func configuredEnvironment() throws -> [String: String] {
        try stage.configured(stage.interactiveBackend(
            "strict", running: try stage.script("strict", echoingSessionWorker)))
    }

    /// Open a session, take one whole turn, then make the request under test
    /// against the turn that is now OVER.
    private func afterAnInterveningTurn(
        _ stale: @escaping ([Int: [String: Any]]) -> Message
    ) throws -> [Int: [String: Any]] {
        try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("turn one"), "backend": "strict",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": sessionPayload("turn two")]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            stale,
            { replies in .call(id: 7, "dispatch_status", ["id": dispatched(replies, at: 2)]) },
        ], environment: try configuredEnvironment())
    }

    /// What every refusal below has to prove, beyond having refused.
    ///
    /// A test that asserts only "an error came back" is satisfied by a server
    /// that has never heard of `reply` at all — `main.swift` refuses an unknown
    /// tool with the same `refused: ` prefix — so it passes green against a tree
    /// where none of this exists. The obligation these tests were always about
    /// is the SECOND half: the session is still there, still awaiting the turn
    /// it always awaited, and nothing was written down or released.
    private func refusedWithout(
        moving replies: [Int: [String: Any]], carrying token: String?,
        _ comment: Comment, sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let refused = try #require(replies[6], sourceLocation: sourceLocation)
        let after = try #require(replies[7], sourceLocation: sourceLocation).text

        #expect(refused.isError, comment, sourceLocation: sourceLocation)
        #expect(refused.text.hasPrefix("refused: "), "\(refused.text)",
                sourceLocation: sourceLocation)
        // The anchor. Without it every assertion here is answered by a build
        // that serves no conversation tools whatsoever.
        #expect(!refused.text.contains("no such tool"),
                "this refusal is the unknown-tool arm, so it proves nothing about turns",
                sourceLocation: sourceLocation)
        if let token {
            #expect(refused.text.contains(token),
                    "four causes, four distinct refusals: \(refused.text)",
                    sourceLocation: sourceLocation)
        }
        #expect(fact("state", in: after) == "awaiting_input",
                "the session is still live, because nothing was claimed. \(after)",
                sourceLocation: sourceLocation)
        #expect(fact("awaiting-reply-to-turn", in: after) == "2",
                "and the awaited turn did not move. \(after)", sourceLocation: sourceLocation)
        // The same claim, read off a surface that EXISTS mid-session. Counting
        // the worker's echoed frames asked the transcript, and a live dispatch
        // has none — `output: pending` is the honest answer while the worker is
        // still speaking, and a build made to render it early would be
        // publishing a transcript nobody had finished collecting.
        //
        // `current-turn` says the same thing and says it durably: exactly two
        // turns were ever minted, so a stale request that had been written down
        // would read 3, and `last-successful-turn` corroborates that both of
        // them were really taken.
        #expect(fact("current-turn", in: after) == "2",
                "two turns were minted and no third: nothing was claimed. \(after)",
                sourceLocation: sourceLocation)
        #expect(fact("last-successful-turn", in: after) == "2",
                "and both of them really happened. \(after)", sourceLocation: sourceLocation)
    }

    // MARK: A turn id that names nothing

    @Test(arguments: [0, -1, 9])
    func `a turn id that was never minted is refused as unknown`(turn: Int) throws {
        // NOT `staleTurn`. A turn of 0, a negative one and one beyond the
        // current are not turns the session has moved past — they were never
        // minted at all, and a build that answered all four causes with one
        // message would be telling a caller to go and re-read a conversation
        // whose turn numbering they had simply got wrong.
        let replies = try afterAnInterveningTurn { replies in
            .call(id: 6, "dispatch_reply", ["id": dispatched(replies, at: 2),
                                   "expected_turn_id": turn,
                                   "message": sessionPayload("nowhere")])
        }
        try refusedWithout(moving: replies, carrying: "unknownTurn",
                           "turn \(turn) was never minted; the initial task is turn 1")
    }

    @Test func `a reply that names no turn at all is refused, never taken as the latest`() throws {
        // The one refusal that carries NO token: an absent argument is the
        // ordinary "needs an X, as a Y" refusal every other tool already gives,
        // and dressing it up as a turn cause would invent a conversation fact
        // out of a missing argument.
        let replies = try afterAnInterveningTurn { replies in
            .call(id: 6, "dispatch_reply", ["id": dispatched(replies, at: 2),
                                   "message": sessionPayload("nowhere")])
        }
        try refusedWithout(moving: replies, carrying: nil,
                           "an absent turn is the ambiguity the expected turn exists to remove")

        let refused = try #require(replies[6])
        #expect(refused.text.contains("expected_turn_id"),
                "it names the argument that was missing. \(refused.text)")
        for token in ["staleTurn", "unknownTurn", "malformedTurn"] {
            #expect(!refused.text.contains(token),
                    "a missing argument is not a turn cause. \(refused.text)")
        }
    }

    @Test(arguments: ["latest", "current", "any", "*"])
    func `a wildcard turn is refused as malformed rather than resolved`(shortcut: String) throws {
        // Present, and not an integer. Every one of these is a shortcut whose
        // whole appeal is that it saves the caller from knowing which turn they
        // are answering — which is the ambiguity the expected turn exists to
        // remove, reintroduced as a convenience.
        let replies = try afterAnInterveningTurn { replies in
            .call(id: 6, "dispatch_reply", ["id": dispatched(replies, at: 2),
                                   "expected_turn_id": shortcut,
                                   "message": sessionPayload("nowhere")])
        }
        try refusedWithout(moving: replies, carrying: "malformedTurn",
                           "`\(shortcut)` is a word where a turn id belongs")
    }

    // MARK: A turn id that is real, and over

    @Test func `a reply answering a turn the session has left is refused by name`() throws {
        let replies = try afterAnInterveningTurn { replies in
            .call(id: 6, "dispatch_reply", ["id": dispatched(replies, at: 2),
                                   "expected_turn_id": 1,
                                   "message": sessionPayload("answering turn one, far too late")])
        }
        try refusedWithout(moving: replies, carrying: "staleTurn",
                           "turn 1 was claimed and is over")
    }

    @Test func `a finish closing a turn the caller never saw is refused`() throws {
        let replies = try afterAnInterveningTurn { replies in
            .call(id: 6, "dispatch_finish", ["id": dispatched(replies, at: 2),
                                    "expected_turn_id": 1])
        }
        try refusedWithout(moving: replies, carrying: "staleTurn",
                           "a delayed finish would close a later conversation turn")
    }

    @Test func `a refused request releases no bytes and mints no turn`() throws {
        // The order claim, made observable — and made so on a surface that
        // exists WHILE THE SESSION IS LIVE. A stale reply that was written down
        // before being noticed shows up as turn 3; one that reached the pipe
        // before being noticed shows up as its own text, because the worker
        // echoes every frame it is handed and `status` renders whatever of that
        // has been collected.
        let replies = try afterAnInterveningTurn { replies in
            .call(id: 6, "dispatch_reply", ["id": dispatched(replies, at: 2),
                                   "expected_turn_id": 1,
                                   "message": sessionPayload("must never reach the worker")])
        }
        let after = try #require(replies[7]).text

        #expect(fact("awaiting-reply-to-turn", in: after) == "2",
                "the awaited turn did not move. \(after)")
        #expect(fact("current-turn", in: after) == "2",
                "and no third turn was minted for it. \(after)")
        #expect(!after.contains("must never reach the worker"),
                "refused before delivery, not after. \(after)")
    }

    // MARK: A request cowork will not carry at all

    @Test func `an oversized reply is refused before it is written down`() throws {
        // Refused BEFORE durable admission, so the request itself cannot become
        // the resource attack — the same discipline the list filter's bounds
        // already keep in front of the record walk.
        let enormous = sessionPayload(String(repeating: "H", count: 4 * 1024 * 1024))
        let replies = try afterAnInterveningTurn { replies in
            .call(id: 6, "dispatch_reply", ["id": dispatched(replies, at: 2),
                                   "expected_turn_id": 2, "message": enormous])
        }
        let refused = try #require(replies[6])
        let after = try #require(replies[7]).text
        #expect(!refused.text.contains("no such tool"),
                "the unknown-tool arm proves nothing about a bound. \(refused.text)")

        #expect(refused.isError, "\(refused.text)")
        #expect(!refused.text.contains(String(repeating: "H", count: 64)),
                "and the refusal quotes a bound, never the payload back at the caller")
        #expect(fact("awaiting-reply-to-turn", in: after) == "2",
                "no turn was minted for a message that was never carried. \(after)")
        #expect(fact("current-turn", in: after) == "2", "\(after)")
    }
}
//: @use-case:end session.a_request_naming_the_wrong_turn_changes_nothing
