//: @use-case:dispatch.next_call.a_live_dispatch_says_which_call_advances_it
import Foundation
import Testing

/// The journey for `dispatch.next_call.a_live_dispatch_says_which_call_advances_it`.
///
/// The problem in one line: `dispatch` hands back a bare identifier, and nothing
/// in the reply says the work is still running or that `wait` is the thing that
/// finds out.
///
/// **The claim is narrower than v1's and deliberately so.** The line does not
/// say "do this next" — round one, finding 3 showed that an orchestrator
/// obeying `next: wait A` before dispatching B has had its fan-out destroyed by
/// a helpful sentence. It answers one question: *what call advances what I know
/// about THIS dispatch?* Whether to keep following it at all is the caller's,
/// and `ACallerMayStopObservingAndOwesNothingJourney` is where that is pinned.
///
/// **The reply shape changed and this suite is where it is pinned.** Line one is
/// the directive, and the identifier moves into an `id:` field of its own. That
/// is not a formatting preference: a caller's own task is rendered above
/// `state:`, so the only position no untrusted byte can reach is the first, and
/// the identifier had to move out of the way. It ripples — every helper in this
/// repository that reads a mint reply as an identifier has to read the field
/// instead.
@Suite
struct ALiveDispatchSaysWhichCallAdvancesItJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    // MARK: dispatch — and the reply shape itself

    @Test func `dispatch puts the directive on line one and the identifier in a field`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("pids")
        let environment = try stage.configured(stage.backend(
            "loiterer", running: try stage.script("loiterer", loiteringWorker(recording: pids))))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("dispatch names what advances it"),
                          "backend": "loiterer", "workspace": NSNull()]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let reply = try #require(replies[2]).text

        // The field, first — everything else in this slice depends on it, and a
        // build that kept the bare identifier breaks every caller silently.
        let id = try #require(fact("id", in: reply), """
        `dispatch` states the identifier under `id:` now. It cannot be the whole \
        reply any more, because line one belongs to the directive — and it cannot \
        be line one itself, because a caller's own task is rendered above \
        `state:` and the first line is the only position no untrusted byte \
        reaches. \(reply)
        """)
        #expect(id.hasPrefix("d_"), "cowork minted it; the caller never supplied one. \(reply)")

        #expect(firstLine(of: reply).hasPrefix("\(NextCall.key): "), """
        LINE ONE, absolutely. Not "above the stdout fence" — a task is rendered \
        above that fence too. First line, or it is not cowork speaking. \(reply)
        """)
        #expect(directive(in: reply) == NextCall.waiting(on: id), """
        A bare identifier is what this slice exists to fix: the caller is holding \
        a live worker and nothing in the reply says so. \(reply)
        """)
        #expect(fact(NextCall.about, in: reply) == id,
                "and the directive names the dispatch it is about. \(reply)")
        #expect(canaryIsAbsent)
    }

    // MARK: status

    @Test func `status of a dispatch that is still going says wait advances it`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("pids")
        let environment = try stage.configured(stage.backend(
            "loiterer", running: try stage.script("loiterer", loiteringWorker(recording: pids))))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("status names what advances it"),
                          "backend": "loiterer", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_status", ["id": minted(replies, at: 2)]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let id = minted(replies, at: 2)
        let read = try #require(replies[3]).text

        #expect(NextCall.liveStates.contains(fact("state", in: read) ?? ""),
                "the staging holds: a worker really is still there. \(read)")
        #expect(directive(in: read) == NextCall.waiting(on: id), """
        `status` reports on a dispatch that may still be moving, and today says \
        nothing about the fact that anything must be called for it to. \(read)
        """)
        #expect(processesRecorded(in: pids).contains { stillRunning($0) },
                "which is what `running` is claiming")
        #expect(canaryIsAbsent)
    }

    // MARK: wait, when the limit runs out

    @Test func `a wait that runs out returns the dispatch as it is and wait still advances it`()
        throws
    {
        #expect(canaryIsAbsent)
        // Measured before this slice was written: a wait that runs out does NOT
        // refuse and does not answer differently — it returns the ordinary
        // status rendering with `state: running`. That single fact is what made
        // v1's mandatory reading a confirmed infinite loop, and what the
        // conditional reading replaces. Whether a REPEAT may be identical is a
        // separate obligation, pinned by
        // `ARepeatIsNeverIssuedAsThoughItWereNewJourney`.
        let environment = try stage.configured(stage.backend(
            "unhurried", running: try stage.script("unhurried", """
            sleep 6
            printf '%s\\n' '\(nextCallPayload("finished in my own time"))'
            """)))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("no rush"), "backend": "unhurried",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 1]) },
            { replies in .call(id: 4, "dispatch_wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 40]) },
        ], environment: environment)

        let id = minted(replies, at: 2)
        let gaveUp = try #require(replies[3])
        let expired = gaveUp.text

        #expect(!gaveUp.isError, "giving up on the wait is not an error. \(expired)")
        #expect(NextCall.liveStates.contains(fact("state", in: expired) ?? ""),
                "the dispatch exactly as it is, never an invented ending. \(expired)")
        #expect(directive(in: expired) == NextCall.waiting(on: id), """
        The limit bounds the CALL and never the work, so the work is still there \
        and `wait` is still what advances what the caller knows about it. \(expired)
        """)
        #expect(canaryIsAbsent)
    }

    // MARK: follow_up

    @Test func `follow_up says wait on the dispatch it minted, never on the one it continued`()
        throws
    {
        #expect(canaryIsAbsent)
        let pids = stage.path("pids")
        let worker = try stage.continuationExecutable(
            "continuing", NextCallWorkers.issuingAHandleThenLoitering(
                "handle-next-call-001", recording: pids,
                saying: nextCallPayload("a conversation worth continuing")))
        let environment = try stage.configured(
            stage.continuingBackend("continuing", running: worker))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("the first half"), "backend": "continuing",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 30]) },
            { replies in .call(id: 4, "dispatch_resume",
                               ["intent": "a journey dispatch", "id": minted(replies, at: 2),
                                "task": nextCallPayload("the second half")]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let predecessor = minted(replies, at: 2)
        let ended = try #require(replies[3]).text
        let followed = try #require(replies[4])
        let successor = dispatchIdentifier(in: followed.text)

        #expect(fact("state", in: ended) == "succeeded",
                "a follow-up needs a predecessor that ended carrying a handle. \(ended)")
        #expect(!followed.isError, "\(followed.text)")
        #expect(successor.hasPrefix("d_") && successor != predecessor,
                "a follow-up is a NEW dispatch, not an amendment. \(followed.text)")
        #expect(directive(in: followed.text) == NextCall.waiting(on: successor), """
        Derived, never guessed: the directive is about the dispatch that may \
        still be moving, which is the one just minted. A line naming the \
        predecessor would send a caller to wait on work that ended before this \
        call was made. \(followed.text)
        """)
        #expect(canaryIsAbsent)
    }

    // MARK: reply — the carrier v1 left out, and its own seam

    @Test func `reply says wait on the dispatch its own message has just made live`() throws {
        #expect(canaryIsAbsent)
        // Round one, finding 2, and it is the original bug one step later. v1
        // told a caller in `awaiting_input` to `reply` and then excluded `reply`
        // from the carriers — obey the directive and you are stranded, worker
        // live, nothing telling you what advances it. Carriers are DERIVED now:
        // any tool that can return while its dispatch is still live carries one,
        // and `reply` plainly can.
        //
        // It also answers from `main.swift`'s own admission rendering rather
        // than from `DispatchStatus.rendered` — a third seam, which no unit
        // suite in this slice can reach and nothing else here touches.
        let environment = try stage.configured(stage.interactiveBackend(
            "chatty", running: try stage.script("chatty", echoingSessionWorker)))

        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("turn one"), "backend": "chatty",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 30]) },
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": minted(replies, at: 2), "expected_turn_id": 1,
                                "message": nextCallPayload("turn two")]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 30]) },
            { replies in .call(id: 6, "dispatch_finish",
                               ["id": minted(replies, at: 2), "expected_turn_id": 2]) },
        ], environment: environment)

        let id = minted(replies, at: 2)
        let admitted = try #require(replies[4])

        #expect(!admitted.isError, "the reply was admitted. \(admitted.text)")
        #expect(admitted.text.contains("reply-admission: committed"),
                "the staging holds: this is `reply`'s own rendering. \(admitted.text)")
        #expect(directive(in: admitted.text) == NextCall.waiting(on: id), """
        A turn is in flight the instant this returns, so the worker is live and \
        the caller has been given nothing to do with that fact. This is exactly \
        the bug the slice exists to fix, reached by obeying the slice. \
        \(admitted.text)
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.next_call.a_live_dispatch_says_which_call_advances_it
