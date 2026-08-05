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
            { _ in .call(id: 2, "dispatch",
                         ["task": sessionPayload("turn one"), "backend": "strict",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": sessionPayload("turn two")]) },
            { replies in .call(id: 5, "wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            stale,
            { replies in .call(id: 7, "status", ["id": dispatched(replies, at: 2)]) },
        ], environment: try configuredEnvironment())
    }

    // MARK: A turn id that names nothing

    @Test(arguments: [0, -1])
    func `a turn id outside the minted range is refused`(turn: Int) throws {
        let replies = try afterAnInterveningTurn { replies in
            .call(id: 6, "reply", ["id": dispatched(replies, at: 2),
                                   "expected_turn_id": turn,
                                   "message": sessionPayload("nowhere")])
        }
        let refused = try #require(replies[6])

        #expect(refused.isError,
                "turn \(turn) was never minted; the initial task is turn 1. \(refused.text)")
        #expect(refused.text.hasPrefix("refused: "), "\(refused.text)")
    }

    @Test func `a reply that names no turn at all is refused, never taken as the latest`() throws {
        let replies = try afterAnInterveningTurn { replies in
            .call(id: 6, "reply", ["id": dispatched(replies, at: 2),
                                   "message": sessionPayload("nowhere")])
        }
        let refused = try #require(replies[6])

        #expect(refused.isError,
                "an absent turn is the ambiguity the expected turn exists to remove")
        #expect(refused.text.hasPrefix("refused: "), "\(refused.text)")
    }

    @Test(arguments: ["latest", "current", "any", "*"])
    func `a wildcard turn is refused rather than resolved`(shortcut: String) throws {
        let replies = try afterAnInterveningTurn { replies in
            .call(id: 6, "reply", ["id": dispatched(replies, at: 2),
                                   "expected_turn_id": shortcut,
                                   "message": sessionPayload("nowhere")])
        }
        let refused = try #require(replies[6])

        #expect(refused.isError,
                "`\(shortcut)` is the ambiguity reintroduced as a convenience")
        #expect(refused.text.hasPrefix("refused: "), "\(refused.text)")
    }

    // MARK: A turn id that is real, and over

    @Test func `a reply answering a turn the session has left is refused by name`() throws {
        let replies = try afterAnInterveningTurn { replies in
            .call(id: 6, "reply", ["id": dispatched(replies, at: 2),
                                   "expected_turn_id": 1,
                                   "message": sessionPayload("answering turn one, far too late")])
        }
        let refused = try #require(replies[6])

        #expect(refused.isError, "turn 1 was claimed and is over. \(refused.text)")
        #expect(refused.text.contains("staleTurn"),
                "named, so a caller re-reads the record rather than parsing English. \(refused.text)")
    }

    @Test func `a finish closing a turn the caller never saw is refused`() throws {
        let replies = try afterAnInterveningTurn { replies in
            .call(id: 6, "finish", ["id": dispatched(replies, at: 2),
                                    "expected_turn_id": 1])
        }
        let refused = try #require(replies[6])
        let after = try #require(replies[7]).text

        #expect(refused.isError,
                "a delayed finish would close a later conversation turn. \(refused.text)")
        #expect(fact("state", in: after) == "awaiting_input",
                "and the session is still alive, because nothing was claimed. \(after)")
    }

    @Test func `a refused request releases no bytes and mints no turn`() throws {
        // The order claim, made observable. The worker echoes every frame it is
        // handed, so a stale reply that reached the pipe before being noticed
        // shows up as a third frame — and a stale reply that was written down
        // before being noticed shows up as turn 3.
        let replies = try afterAnInterveningTurn { replies in
            .call(id: 6, "reply", ["id": dispatched(replies, at: 2),
                                   "expected_turn_id": 1,
                                   "message": sessionPayload("must never reach the worker")])
        }
        let after = try #require(replies[7]).text

        #expect(fact("awaiting-reply-to-turn", in: after) == "2",
                "the awaited turn did not move. \(after)")
        #expect(framesEchoed(after).count == 2,
                "two turns happened, so the worker saw two frames. \(after)")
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
            .call(id: 6, "reply", ["id": dispatched(replies, at: 2),
                                   "expected_turn_id": 2, "message": enormous])
        }
        let refused = try #require(replies[6])
        let after = try #require(replies[7]).text

        #expect(refused.isError, "\(refused.text)")
        #expect(!refused.text.contains(String(repeating: "H", count: 64)),
                "and the refusal quotes a bound, never the payload back at the caller")
        #expect(fact("awaiting-reply-to-turn", in: after) == "2",
                "no turn was minted for a message that was never carried. \(after)")
        #expect(framesEchoed(after).count == 2, "\(after)")
    }
}
