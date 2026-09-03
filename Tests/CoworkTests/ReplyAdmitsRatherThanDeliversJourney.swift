//: @use-case:session.a_reply_says_it_was_admitted_and_never_that_it_landed
import Foundation
import Testing

/// The journey for `session.a_reply_says_it_was_admitted_and_never_that_it_landed`.
///
/// The one contract decision the design left open until v4, and the reason it
/// matters is that the two answers sound identical and are not:
///
///     A · durable admission into a cancellable writer   ← what ships
///     B · complete pipe delivery                         ← what it must not claim
///
/// Completing the pipe write would still not prove the worker read or parsed
/// anything — it proves bytes reached a buffer — while making `reply` block on
/// a worker that stopped reading. So the acknowledgement SAYS WHAT IT IS. A
/// build that answered "acknowledged", or "sent", would be resting the whole
/// distinction on prose nobody parses.
@Suite
struct ReplyAdmitsRatherThanDeliversJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// One turn taken, one reply admitted, and the record read straight back.
    private func admitting(_ message: String) throws -> [Int: [String: Any]] {
        let environment = try stage.configured(stage.interactiveBackend(
            "admits", running: try stage.script("admits", echoingSessionWorker)))
        return try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("turn one"), "backend": "admits",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": message]) },
            { replies in .call(id: 5, "dispatch_status", ["id": dispatched(replies, at: 2)]) },
            // The identical call again. A caller whose response was lost cannot
            // tell that from a reply that was never admitted, and retrying must
            // not quietly become exactly-once by minting a second turn.
            { replies in .call(id: 6, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": message]) },
            { replies in .call(id: 7, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
        ], environment: environment)
    }

    @Test func `an admission names both turns and the pending transfer`() throws {
        let replies = try admitting(sessionPayload("please continue"))
        let admitted = try #require(replies[4])

        #expect(!admitted.isError, "\(admitted.text)")
        #expect(fact("reply-admission", in: admitted.text) == "committed",
                "the word is admission, and it is committed durably before any byte moves")
        #expect(fact("in-response-to-turn", in: admitted.text) == "1",
                "which conversation this answers — the state check alone cannot say")
        #expect(fact("turn-id", in: admitted.text) == "2",
                "and the turn this reply became, so the next call can name it")
        #expect(fact("input-transfer", in: admitted.text) == "pending",
                "the transfer has not settled, and saying otherwise would be a promise")
    }

    /// The positive anchor every absence assertion below needs.
    ///
    /// An answer made entirely of `!contains(…)` is satisfied by an answer that
    /// contains nothing at all — and against a tree with no `reply` tool the
    /// unknown-tool refusal satisfies every one of them. So the shape is: prove
    /// the admission HAPPENED, then prove what it did not say.
    private func admissionThatHappened(_ reply: [String: Any]) -> String {
        #expect(!reply.isError, "there was no admission to inspect. \(reply.text)")
        #expect(fact("reply-admission", in: reply.text) == "committed",
                "and it is the committed admission, not some other answer. \(reply.text)")
        return reply.text
    }

    @Test func `an admission never says the worker has the message`() throws {
        let replies = try admitting(sessionPayload("please continue"))
        let admitted = admissionThatHappened(try #require(replies[4]))

        // As keys AND in prose. Obligation 92 says the words are ABSENT, not
        // absent-as-keys: "the message has been sent to the worker" is exactly
        // the sentence the admission-versus-delivery distinction exists to
        // prevent, and a key-only check would pass it untouched.
        #expect(overclaimsMade(in: admitted).isEmpty,
                "\(overclaimsMade(in: admitted)) claims a receipt nothing established. \(admitted)")
    }

    @Test func `an admission carries metadata and never the message or the output`() throws {
        let secret = sessionPayload("the body of the reply itself")
        let replies = try admitting(secret)
        let admitted = admissionThatHappened(try #require(replies[4]))

        #expect(!admitted.contains(secret),
                "the acknowledgement is evidence about a turn, not an echo of it. \(admitted)")
        #expect(!admitted.contains("--- stdout ---"),
                "reply is not a read tool; stdout and stderr stay `output`'s job. \(admitted)")
        #expect(!admitted.contains("--- stderr ---"), "\(admitted)")
    }

    @Test func `the record is where a caller recovers what was admitted`() throws {
        // The only route a later transfer failure can surface by: `reply` has
        // already returned, and there is no callback and no amended reply.
        let replies = try admitting(sessionPayload("please continue"))
        let observed = try #require(replies[5]).text

        #expect(fact("current-turn", in: observed) == "2",
                "the admitted turn is visible on the record, not only in a lost response. \(observed)")
        let transfer = fact("input-transfer", in: observed)
        #expect(["pending", "complete", "fault", "uncertain"].contains(transfer ?? ""),
                "settlement is a closed vocabulary, and absent evidence is never success. \(observed)")
    }

    @Test func `replaying the same reply mints no second turn`() throws {
        let replies = try admitting(sessionPayload("please continue"))
        let replayed = try #require(replies[6])
        let settled = try #require(replies[7]).text

        #expect(replayed.isError,
                "turn 1 was already claimed; a blind retry is not exactly-once. \(replayed.text)")
        #expect(replayed.text.hasPrefix("refused: "),
                "a caller branches on this without reading English. \(replayed.text)")
        #expect(fact("awaiting-reply-to-turn", in: settled) == "2",
                "one admission, one turn: the conversation did not skip ahead. \(settled)")
        // Read off the record rather than off the transcript, because the
        // transcript does not exist yet: a live dispatch answers `output:
        // pending`, and it is telling the truth — the worker has not finished
        // speaking. `current-turn` carries the same claim durably, and a
        // replay that had been admitted would read 3.
        #expect(fact("current-turn", in: settled) == "2",
                "and no second turn was minted for the retry. \(settled)")
    }
}
//: @use-case:end session.a_reply_says_it_was_admitted_and_never_that_it_landed
