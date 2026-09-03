//: @use-case:session.a_waiting_session_is_findable_by_its_state
import Foundation
import Testing

/// The journey for `session.a_waiting_session_is_findable_by_its_state`.
///
/// The collision the design names by line, and the one that is not optional.
/// `list`'s state filter is a CLOSED vocabulary: a spelling outside it is
/// refused rather than answered with an empty page. So until `awaiting_input`
/// is IN the vocabulary, the single question the feature exists to answer —
/// *which conversations are waiting for me?* — is not a narrow answer, it is a
/// refusal.
///
/// It is also where the two halves of the mistake are told apart. A build that
/// added the state to the record but not to the closed vocabulary would
/// persist and render `awaiting_input` perfectly, and refuse every attempt to
/// find one.
@Suite
struct AWaitingSessionIsFoundByItsStateJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// One live session and one ended one-shot, in the same records root, so a
    /// filter that narrows nothing is visible as a filter that narrows nothing.
    private func aRootWithBoth() throws -> [Int: [String: Any]] {
        let environment = try stage.configured(
            stage.interactiveBackend("waiting",
                                     running: try stage.script("waiting", echoingSessionWorker))
                + stage.oneShotBackend("done", running: try stage.script("done", "exit 0")))
        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("an ordinary one-shot"), "backend": "done",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { _ in .call(id: 4, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("turn one"), "backend": "waiting",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": dispatched(replies, at: 4), "timeout_seconds": 20]) },
            { _ in .call(id: 6, "dispatch_list", ["scope": "global", "state": "awaiting_input"]) },
            { _ in .call(id: 7, "dispatch_list", ["scope": "global", "state": "needs_input"]) },
        ], environment: environment)
        return replies
    }

    @Test func `a caller can ask for exactly the conversations waiting for them`() throws {
        let replies = try aRootWithBoth()
        let waiting = ListedPage(try #require(replies[6]))

        #expect(!waiting.isError,
                "the closed vocabulary refused the live state itself. \(waiting.raw)")
        #expect(waiting.rows.count == 1, "one session is waiting. \(waiting.raw)")
        #expect(waiting.rows.first?["state"] == "awaiting_input", "\(waiting.raw)")
        #expect(waiting.rows.first?.id == dispatched(replies, at: 4),
                "and it is the session, not the one-shot that already ended. \(waiting.raw)")
    }

    @Test func `asking for workers that have gone does not return one that is here`() throws {
        // The whole distinction, on the surface an orchestrator uses to find
        // work. `needs_input` is a worker that exited holding a question;
        // `awaiting_input` is a worker still on the end of a pipe. A filter
        // that answered both alike would send a caller to `resume` a
        // conversation it could simply have replied to.
        let replies = try aRootWithBoth()
        let gone = ListedPage(try #require(replies[7]))

        // The control, and without it this test is empty for the wrong reason:
        // a root that holds nothing live answers `needs_input` with nothing
        // whatever the filter does. What makes the emptiness mean something is
        // that the SAME root, asked the neighbouring question, is not empty.
        #expect(ListedPage(try #require(replies[6])).rows.count == 1,
                "there is a live session in this root to fail to be found")
        #expect(!gone.isError, "\(gone.raw)")
        #expect(gone.rows.isEmpty, "and it is not one that has gone anywhere. \(gone.raw)")
    }

    @Test func `a listing row carries the live state and none of the conversation`() throws {
        let replies = try aRootWithBoth()
        let waiting = ListedPage(try #require(replies[6]))
        let row = try #require(waiting.rows.first, "\(waiting.raw)")

        #expect(row["state"] == "awaiting_input", "\(waiting.raw)")
        #expect(!waiting.raw.contains("session-driver-fingerprint"),
                "a row is orientation; the frozen driver belongs to status. \(waiting.raw)")
        #expect(!waiting.raw.contains("awaiting-reply-to-turn"),
                "and the awaited turn is read where it can be acted on. \(waiting.raw)")
        #expect(row["task-display"] != nil,
                "what it DOES carry is the shipped bounded summary. \(waiting.raw)")
    }
}
//: @use-case:end session.a_waiting_session_is_findable_by_its_state
