//: @use-case:session.a_turn_that_cannot_be_continued_ends_by_name
import Foundation
import Testing

/// The journey for `session.a_turn_that_cannot_be_continued_ends_by_name`.
///
/// One driver, two ways it can have nothing to continue WITH, and the same
/// discipline over both: say so by name, before or instead of launching
/// anything.
///
/// ```
///   the ROW cannot        it selects the driver and declares no resume_args
///   be resumed at all     or continuation_field → refused at dispatch,
///                         before any side effect, and nothing is launched
///
///   the TURN issued       the worker answered perfectly well and printed no
///   no handle             handle → the session ends NAMED, and no second
///                         process is started
/// ```
///
/// The second is the one that matters most and the one a build gets wrong
/// quietly. A reply launched with no handle starts a FRESH worker: it answers
/// fluently, remembers nothing, and the caller is told their conversation
/// continued. Cowork does not fill absent evidence in with success (ADR 001
/// clause 7), and "there is no handle" is absent evidence about a conversation.
@Suite
struct ATurnThatCannotBeContinuedEndsByNameJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// A worker that answers, issues nothing, and writes down every launch.
    private func staged(_ name: String, launches: String) throws -> [String: String] {
        let worker = try stage.script(name, ResumePerTurnWorkers
            .recordingItsLaunchesAndIssuingNoHandle(to: launches,
                                                    saying: turnPayload("an answer")))
        return try stage.configured(stage.resumePerTurnBackend(name, running: worker))
    }

    @Test func `a turn that issues no handle ends the session by name`() throws {
        let launches = stage.path("forgetful-launches")
        let environment = try staged("forgetful", launches: launches)

        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": turnPayload("open a conversation"),
                          "backend": "forgetful", "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_status", ["id": dispatched(replies, at: 2)]) },
        ], environment: environment)

        let ended = try #require(replies[4]).text
        #expect(fact("state", in: ended) != "awaiting_input", """
        a session with no handle cannot be replied to, so it must not sit in the \
        state whose whole meaning is that it can. \(ended)
        """)
        #expect(ended.contains(noContinuationHandleEnding), """
        NAMED, so a caller branches on the cause rather than on English — and so \
        it is told apart from a worker that failed its turn. \(ended)
        """)
    }

    @Test func `a session that could not be continued starts no second process`() throws {
        let launches = stage.path("forgetful-launches")
        let environment = try staged("forgetful", launches: launches)

        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": turnPayload("open a conversation"),
                          "backend": "forgetful", "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": turnPayload("carry on")]) },
        ], environment: environment)

        let refused = try #require(replies[4])
        #expect(refused.isError, """
        the session is over, so a reply into it is refused rather than starting \
        a worker that would remember nothing. \(refused.text)
        """)
        #expect(launchesRecorded(in: launches) == 1, """
        exactly the one turn that ran. A second launch here is the silent \
        fresh worker this ending exists to prevent.
        """)
    }

    /// A row that selects the driver and cannot be resumed has selected a
    /// mechanism it cannot run. Refused before anything is launched, because for
    /// an argv backend the spawn IS the disclosure of the task.
    @Test func `a row selecting the driver without the contract is refused before anything runs`()
        throws {
        let launches = stage.path("contractless-launches")
        let worker = try stage.script("contractless", ResumePerTurnWorkers
            .rememberingAndRecordingItsLaunches(to: launches,
                                                nonceDirectory: stage.path("nonces"),
                                                nonce: "UNREACHED", handle: "unreached"))
        let environment = try stage.configured(stage.resumePerTurnBackend(
            "contractless", running: worker,
            continuationField: nil, resumeArgs: nil))

        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": turnPayload("nowhere to put a handle"),
                          "backend": "contractless", "workspace": NSNull(), "interactive": true]) },
            { _ in .call(id: 3, "dispatch_list", ["scope": "global"]) },
        ], environment: environment)

        let refused = try #require(replies[2])
        #expect(refused.isError, "\(refused.text)")
        #expect(refused.text.contains(driverNeedsContinuationRefusal), """
        refused by the name that says WHICH half of the row is missing, so its \
        author is sent to the keys rather than to the driver. \(refused.text)
        """)
        #expect(ListedPage(try #require(replies[3])).rows.isEmpty, "no record was created")
        #expect(launchesRecorded(in: launches) == 0, """
        and nothing was launched. `list` coming back empty would not prove that \
        on its own — a build that spawned first and refused second would pass it.
        """)
    }

    /// **Cancelling a conversation leaves no worker behind — including one
    /// whose turn was still being launched.**
    ///
    /// A turn's spawn is started off the reply, so there is a window in which an
    /// ending can win with a process about to exist. A build that let the
    /// launch complete regardless would attach a live worker to a record that
    /// had already settled: nothing supervises it, the shutdown drain has given
    /// its slot up, and it goes on running in the user's directory with nothing
    /// able to stop it. `cancelled` on the record and a live process are two
    /// different facts, and this asks the kernel about the second.
    @Test func `cancelling a conversation leaves no worker running`() throws {
        let pids = stage.path("lingering-pids")
        let worker = try stage.script("lingering", ResumePerTurnWorkers
            .openingThenLingering(recording: pids, issuing: "handle-lingering", seconds: 30))
        let environment = try stage.configured(
            stage.resumePerTurnBackend("lingering", running: worker))

        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": turnPayload("open it"),
                          "backend": "lingering", "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": turnPayload("a turn nobody waits for")]) },
            // Straight after the admission, which is deliberately the moment the
            // spawn may not have happened yet.
            { replies in .call(id: 5, "dispatch_cancel", ["id": dispatched(replies, at: 2)]) },
            { replies in .call(id: 6, "dispatch_status", ["id": dispatched(replies, at: 2)]) },
        ], environment: environment)

        let ended = try #require(replies[6]).text
        #expect(fact("state", in: ended) == "cancelled", "\(ended)")

        // Whichever way the race went — contained before the spawn, or after —
        // the invariant is the same and it is the one that matters.
        for pid in pidsRecorded(in: pids) {
            #expect(!stillRunning(pid), """
            a worker from a cancelled conversation is still running as \(pid). \
            The record says cancelled and the process disagrees.
            """)
        }
    }

    /// The same row dispatched ONE-SHOT is untouched. The refusal above narrows
    /// the conversation and nothing else.
    @Test func `the same row still dispatches perfectly well one-shot`() throws {
        let launches = stage.path("contractless-launches")
        let worker = try stage.script("contractless", ResumePerTurnWorkers
            .rememberingAndRecordingItsLaunches(to: launches,
                                                nonceDirectory: stage.path("nonces"),
                                                nonce: "ONE-SHOT", handle: "one-shot"))
        let environment = try stage.configured(stage.resumePerTurnBackend(
            "contractless", running: worker,
            continuationField: nil, resumeArgs: nil))

        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": turnPayload("an ordinary question"),
                          "backend": "contractless", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
        ], environment: environment)

        let ended = try #require(replies[3]).text
        #expect(fact("state", in: ended) == "succeeded", "\(ended)")
        #expect(launchesRecorded(in: launches) == 1)
    }
}
//: @use-case:end session.a_turn_that_cannot_be_continued_ends_by_name
