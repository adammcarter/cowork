//: @use-case:session.a_conversation_runs_one_process_per_turn
import Foundation
import Testing

/// The journey for `session.a_conversation_runs_one_process_per_turn`.
///
/// The gap this closes, said plainly: `reply` and `finish` shipped against one
/// driver that needs a worker holding framed JSON on an open stdin, and no real
/// CLI does that — so on every configured backend the conversation tools were
/// unreachable. Every real row already declares what it takes to be RESUMED
/// once. This driver runs the conversation on exactly those keys, one process
/// per turn.
///
/// It drives the real binary, because none of this is visible below the wire.
/// The pieces can each be perfectly correct while the conversation never
/// happens: a unit test cannot see a second process launched without the handle
/// the first one issued, and a worker that quietly started over answers just as
/// fluently as one that continued.
///
/// **The continuity proof is a nonce.** Turn 1 writes a value nothing else
/// knows to a file named by the handle it issued. Turn 2 can only print that
/// value if it was launched with that handle. A build that started a fresh
/// worker prints `NO-CONTINUITY` and this journey fails — which is the whole
/// difference between a conversation and two unrelated questions.
@Suite
struct AConversationRunsOneProcessPerTurnJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private static let nonce = "NONCE-9c1f4a7e-TURN-ONE-WROTE-THIS"
    private static let handle = "handle-one-process-per-turn"

    private func staged(bounds: [String: Int] = [:]) throws -> [String: String] {
        let worker = try stage.script("remembering", ResumePerTurnWorkers
            .rememberingThroughItsHandle(nonceDirectory: stage.path("nonces"),
                                         nonce: Self.nonce, handle: Self.handle))
        return try stage.configured(
            stage.resumePerTurnBackend("resumable", running: worker, bounds: bounds))
    }

    /// Three turns and a clean close, in ONE session — because the process that
    /// opened the conversation is the one holding its handle.
    private func threeTurnsAndAClose() throws -> [Int: [String: Any]] {
        let environment = try staged()
        return try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": turnPayload("turn one"),
                          "backend": "resumable", "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": turnPayload("turn two")]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 6, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 2,
                                "message": turnPayload("turn three")]) },
            { replies in .call(id: 7, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 8, "dispatch_finish",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 3]) },
            { replies in .call(id: 9, "dispatch_status", ["id": dispatched(replies, at: 2)]) },
        ], environment: environment)
    }

    @Test func `a session opens waiting for the caller, with turn one named`() throws {
        let replies = try threeTurnsAndAClose()

        let opened = try #require(replies[3]).text
        #expect(fact("state", in: opened) == "awaiting_input",
                "a turn ending is not a dispatch ending, whatever ran the turn. \(opened)")
        #expect(fact("awaiting-reply-to-turn", in: opened) == "1",
                "the initial task IS turn 1; no absent, zero or latest shortcut. \(opened)")
    }

    @Test func `each accepted reply mints exactly the next turn`() throws {
        let replies = try threeTurnsAndAClose()

        let second = try #require(replies[5]).text
        #expect(fact("awaiting-reply-to-turn", in: second) == "2",
                "one accepted reply, one new turn — monotonic, never reused. \(second)")

        let third = try #require(replies[7]).text
        #expect(fact("awaiting-reply-to-turn", in: third) == "3", "\(third)")
        #expect(fact("state", in: third) == "awaiting_input", "\(third)")
    }

    /// **The proof.** A second process that was handed turn 1's handle can read
    /// back what turn 1 wrote; one that started over cannot.
    @Test func `a later turn remembers what the first one wrote`() throws {
        let replies = try threeTurnsAndAClose()
        let closed = try #require(replies[9]).text
        let said = spokenOnStdout(closed)

        #expect(said.contains("REMEMBERED \(Self.nonce)"),
                """
                turn two was launched with the handle turn one issued, so it \
                could read back a value only turn one could have written. \(said)
                """)
        #expect(!said.contains("NO-CONTINUITY"),
                "a fresh worker with no handle is the failure this driver exists to stop. \(said)")
    }

    @Test func `the caller's own message reaches each later turn`() throws {
        let replies = try threeTurnsAndAClose()
        let said = spokenOnStdout(try #require(replies[9]).text)

        #expect(said.contains(turnPayload("turn two")),
                "the reply is delivered by the row's own task_delivery. \(said)")
        #expect(said.contains(turnPayload("turn three")), "\(said)")
    }

    /// Every turn's answer survives to the end, not just the last one.
    ///
    /// One dispatch is one sealed generation, so the conversation's output is
    /// APPENDED across its turns rather than replaced by whichever process ran
    /// last. A build that kept only the final turn would lose the answer the
    /// caller actually asked for first.
    @Test func `the whole conversation is readable, not only its last turn`() throws {
        let replies = try threeTurnsAndAClose()
        let said = spokenOnStdout(try #require(replies[9]).text)

        #expect(said.contains("OPENED"),
                "turn one's own answer is still there after three processes. \(said)")
        #expect(said.contains(turnPayload("turn one")), "\(said)")
    }

    /// Appended ONCE each. A conversation is folded together from turns that
    /// ended and the one that had not, and a turn counted in both halves would
    /// hand a caller a transcript in which the last thing the worker said
    /// happened twice — the same answer, apparently given again, with nothing
    /// anywhere to say it did not.
    @Test func `no turn's answer is written down twice`() throws {
        let replies = try threeTurnsAndAClose()
        let said = spokenOnStdout(try #require(replies[9]).text)

        for turn in ["turn one", "turn two", "turn three"] {
            let spoken = said.components(separatedBy: turnPayload(turn)).count - 1
            #expect(spoken == 1, "\(turn) was spoken \(spoken) times in one transcript. \(said)")
        }
    }

    @Test func `finish from the awaited turn commits the session succeeded`() throws {
        let replies = try threeTurnsAndAClose()
        let closing = try #require(replies[8])
        let closed = try #require(replies[9]).text

        #expect(!closing.isError, "finish named the turn it was told to expect. \(closing.text)")
        #expect(fact("state", in: closed) == "succeeded",
                """
                there is no process to close, so finish IS the ending and it \
                commits the successful last turn (ADR 018 clause 2). \(closed)
                """)
    }

    /// A caller choosing a backend is told which protocol it speaks, before
    /// dispatching anything — and told `interactive` and `resume` separately,
    /// because one never implies the other.
    @Test func `capabilities names the driver a row selects, before any dispatch`() throws {
        let environment = try staged()

        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "backend_list", [:]) },
            { _ in .call(id: 3, "dispatch_list", ["scope": "global"]) },
        ], environment: environment)

        let offered = try #require(replies[2]).text
        // Through the renderer, like every other free string somebody wrote in
        // a file: a driver name is a VALUE, and rows here are joined by a blank
        // line, so an unrendered one could forge whole fields.
        #expect(offered.contains("session-driver-display: ")
                    && offered.contains(resumePerTurnDriver),
                "the identifier a caller needs to know which protocol it speaks. \(offered)")
        #expect(fact("interactive", in: offered) == "declared_unverified",
                """
                declared and never verified: a look at a file is not a handshake \
                with a worker, and this tool looks. \(offered)
                """)
        #expect(fact("resume", in: offered) == "declared_unverified",
                "a separate fact, from the same two keys. \(offered)")
        #expect(ListedPage(try #require(replies[3])).rows.isEmpty,
                "and capabilities still dispatches nothing")
    }

    /// A reply is REFUSED while a turn is in flight, never queued — unchanged,
    /// and it has to stay unchanged: queuing would make cowork the owner of an
    /// ordering nobody asked it to keep (ADR 031 clause 3).
    @Test func `a reply while a turn is in flight is refused by name`() throws {
        let worker = try stage.script("busy", ResumePerTurnWorkers
            .stillWorking(seconds: 10, issuing: Self.handle))
        let environment = try stage.configured(
            stage.resumePerTurnBackend("busy", running: worker))

        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": turnPayload("a long turn"),
                          "backend": "busy", "workspace": NSNull(), "interactive": true]) },
            // No wait: the worker is still going, so the session is `running`
            // and the turn genuinely is in flight.
            { replies in .call(id: 3, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": turnPayload("answering too early")]) },
            { replies in .call(id: 4, "dispatch_cancel", ["id": dispatched(replies, at: 2)]) },
        ], environment: environment)

        let refused = try #require(replies[3])
        #expect(refused.isError, "a second turn cannot begin while one is running. \(refused.text)")
        #expect(refused.text.contains("turnInFlight"),
                "refused BY NAME, so a caller branches without reading English. \(refused.text)")
    }

    /// The input-wait bound is a human being slow, not a worker hanging — and
    /// it goes on being measured when there is no process at all.
    @Test func `a session nobody answers still expires on the input-wait bound`() throws {
        let environment = try staged(bounds: ["input_wait_seconds": 1])

        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": turnPayload("nobody answers"),
                          "backend": "resumable", "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            // The first wait returns on `awaiting_input`. The second holds
            // until the bound that is now running expires.
            { replies in .call(id: 4, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 5, "dispatch_status", ["id": dispatched(replies, at: 2)]) },
        ], environment: environment)

        let expired = try #require(replies[5]).text
        #expect(fact("state", in: expired) == "timed_out", "\(expired)")
        #expect(fact("timeout-limit", in: expired) == "input_wait",
                """
                a human is slow, not a hang. Reporting this as the turn limit \
                would say the worker overran when no worker existed. \(expired)
                """)
    }
}
//: @use-case:end session.a_conversation_runs_one_process_per_turn
