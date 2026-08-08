//: @use-case:dispatch.next_call.a_live_dispatch_says_which_call_comes_next
import Foundation
import Testing

/// The journey for `dispatch.next_call.a_live_dispatch_says_which_call_comes_next`.
///
/// The problem in one line: `dispatch` hands back a bare identifier, and nothing
/// in the reply says the work is still running or that `wait` is the thing that
/// finds out. Only `wait` blocks; everything else returns in about ten
/// milliseconds. So an agent that dispatched and stopped there has a worker
/// running, a record it will never look at again, and no signal that either is
/// true.
///
/// The row claims the four tools that hand back — or report on — a dispatch
/// that may still be moving all say what to call next, while it is still
/// moving. It has to be a journey. The directive's whole value is that it
/// arrives at a real caller in a real reply, and a unit test cannot see a line
/// that was computed correctly and then not sent.
///
/// **`queued` and `launching` are NOT proven here, and cannot be.** They are the
/// windows between a record being written and a worker being registered, and a
/// journey that tried to catch one would be measuring the machine. The rule for
/// all ten states is pinned by `TheDirectiveIsAPureFunctionOfTheStateTests`;
/// this row is that the built executable applies it.
@Suite
struct ALiveDispatchSaysWhichCallComesNextJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    // MARK: dispatch

    @Test func `dispatch answers with an identifier and with the call that comes after it`()
        throws
    {
        #expect(canaryIsAbsent)
        let pids = stage.path("pids")
        let environment = try stage.configured(stage.backend(
            "loiterer", running: try stage.script("loiterer", loiteringWorker(recording: pids))))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": nextCallPayload("dispatch names the next call"),
                          "backend": "loiterer", "workspace": NSNull()]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let reply = try #require(replies[2]).text
        let id = dispatchIdentifier(in: reply)

        #expect(id.hasPrefix("d_"), """
        The identifier stays on the FIRST LINE, alone. Every caller in this \
        repository reads a mint reply as an identifier, so where the identifier \
        sits is the difference between a line of harness and a rewrite. \(reply)
        """)
        #expect(directive(in: reply) == NextCall.waiting(on: id), """
        A bare identifier is what this slice exists to fix: the caller is holding \
        a live worker and nothing in the reply says so. \(reply)
        """)
        #expect(canaryIsAbsent)
    }

    // MARK: status

    @Test func `status of a dispatch that is still going says to wait for it`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("pids")
        let environment = try stage.configured(stage.backend(
            "loiterer", running: try stage.script("loiterer", loiteringWorker(recording: pids))))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": nextCallPayload("status names the next call"),
                          "backend": "loiterer", "workspace": NSNull()]) },
            { replies in .call(id: 3, "status", ["id": minted(replies, at: 2)]) },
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

    @Test func `a wait that runs out of time returns the dispatch as it is and says to wait again`()
        throws
    {
        #expect(canaryIsAbsent)
        // Measured before this slice was written: a wait that runs out does NOT
        // refuse and does not answer differently — it returns the ordinary
        // status rendering with `state: running`. So one derivation serves both
        // tools and there is no timeout-versus-ending branch, which is exactly
        // why a caller who gave up needs to be told to come back.
        let environment = try stage.configured(stage.backend(
            "unhurried", running: try stage.script("unhurried", """
            sleep 6
            printf '%s\\n' '\(nextCallPayload("finished in my own time"))'
            """)))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": nextCallPayload("no rush"), "backend": "unhurried",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 1]) },
            { replies in .call(id: 4, "wait",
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
        to be waited on — and a caller who is not told that has abandoned it. \
        \(expired)
        """)

        // And the same dispatch, held to its ending, stops saying it.
        let settled = try #require(replies[4]).text
        #expect(fact("state", in: settled) == "succeeded", "\(settled)")
        #expect(!directs(settled), "there is nothing left to do. \(settled)")
        #expect(canaryIsAbsent)
    }

    // MARK: wait, when it lands on a session between turns

    @Test func `a wait that lands between turns says to reply, and names the turn it awaits`()
        throws
    {
        #expect(canaryIsAbsent)
        let environment = try stage.configured(stage.interactiveBackend(
            "chatty", running: try stage.script("chatty", echoingSessionWorker)))

        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": nextCallPayload("turn one"), "backend": "chatty",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 30]) },
            { replies in .call(id: 4, "status", ["id": minted(replies, at: 2)]) },
            { replies in .call(id: 5, "finish",
                               ["id": minted(replies, at: 2), "expected_turn_id": 1]) },
        ], environment: environment)

        let id = minted(replies, at: 2)
        let held = try #require(replies[3]).text
        let read = try #require(replies[4]).text

        #expect(fact("state", in: held) == "awaiting_input",
                "a live worker between turns, never an ending. \(held)")
        let turn = try #require(fact(NextCall.awaitedTurn, in: held),
                                "the record already publishes the turn. \(held)")
        #expect(directive(in: held) == NextCall.replying(to: id, answering: turn), """
        `reply` refuses without an expected turn and there is no `latest` \
        shortcut, so `next: reply id=…` alone would be an instruction a caller \
        cannot carry out. \(held)
        """)
        #expect(directive(in: read) == NextCall.replying(to: id, answering: turn),
                "and `status` says the same thing about the same dispatch. \(read)")
        #expect(canaryIsAbsent)
    }

    // MARK: follow_up

    @Test func `follow_up says to wait on the dispatch it minted, never on the one it continued`()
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
            { _ in .call(id: 2, "dispatch",
                         ["task": nextCallPayload("the first half"), "backend": "continuing",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 30]) },
            { replies in .call(id: 4, "follow_up",
                               ["id": minted(replies, at: 2),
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
        #expect(directive(in: followed.text)?.contains(predecessor) != true,
                "and it never names the dispatch that is over. \(followed.text)")
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.next_call.a_live_dispatch_says_which_call_comes_next
