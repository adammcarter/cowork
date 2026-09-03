import Darwin
import Foundation
import Testing

/// **THE DEFECT, MEASURED 2026-09-03 AT 23:21.** A session typed
/// `/mcp reconnect cowork` with three attached workers live. All three records
/// read `state: cancelled`, `cancellation-cause: shutdown`, and the worker
/// processes were gone within seconds. Three lanes lost forty-five minutes of
/// uncommitted work.
///
/// A reconnect is a session hanging up and a new connection arriving from the
/// same place. Under a daemon the cowork process does not die — it is still
/// there, still holding the pipes — so ending the session's workers on hangup is
/// the pre-daemon rule carried in unchanged: before the daemon a server WAS a
/// session, and its workers had to go because the process did.
///
/// This suite drives the real daemon over its own socket, in the stage's own
/// records root, and never touches `~/.cowork`.
//: @use-case:infra.daemon.a_session_hanging_up_keeps_the_workers_it_started
@Suite struct ASessionHangingUpKeepsItsWorkersJourney {

    /// **EVERY SESSION HERE NAMES ITS OWN AGENT SESSION, and it is the fixture's
    /// only load-bearing environment mark.**
    ///
    /// The lineage root a reconnecting session is found by falls back to the
    /// agent session that launched cowork, so two clients naming the same one
    /// ARE one session and two naming different ones are two. Named explicitly
    /// rather than inherited from whoever is running the suite, because the
    /// harness passes its own environment through and two journeys sharing a
    /// root by accident would be two journeys quietly testing one.
    ///
    /// `COWORK_ROOT_ID` is deliberately absent everywhere in this suite. Setting
    /// one would take the explicit branch and prove nothing about the reconnect.
    private func session(_ name: String, in environment: [String: String]) -> [String: String] {
        var mine = environment
        mine["CLAUDE_CODE_SESSION_ID"] = name
        mine["COWORK_ROOT_ID"] = nil
        mine["SIDECAR_AGENT_SESSION_ID"] = nil
        mine["CODEX_SESSION_ID"] = nil
        return mine
    }

    /// A client that connects, does the handshake, and can be walked away from.
    private func connected(_ environment: [String: String]) throws -> PostedClient {
        let client = try PostedClient(environment: environment, mode: "connect")
        client.post(Message.initialize)
        #expect(client.reply(to: 1, within: 30) != nil, "the daemon never served this session")
        client.post(Message.initialized)
        return client
    }

    /// Start one dispatch on this connection and hand back its identifier.
    private func started(_ client: PostedClient, _ arguments: [String: Any],
                         id: Int = 2) throws -> String {
        client.post(Message.call(id: id, "dispatch_start", arguments))
        let reply = try #require(client.reply(to: id, within: 30), "no dispatch was started")
        let identifier = dispatchIdentifier(in: reply.text)
        #expect(!identifier.isEmpty, "the dispatch has no identifier: \(reply.text)")
        return identifier
    }

    /// A worker that records its pid and then says NOTHING for five minutes.
    ///
    /// Quiet on purpose. An attached worker meets `SIGPIPE` at its next write
    /// once the reader has gone, so a chatty fixture could not tell "cowork
    /// decided to end this worker" apart from "the pipe closed under it". The
    /// daemon holds the pipe for its own life, so a silent worker's only
    /// possible killer is a decision cowork made.
    private func quietWorker(recording pids: String) -> String {
        """
        printf '%s\\n' "$$" > '\(pids)'
        sleep 300
        """
    }

    @Test func `a worker outlives the session that hung up on the daemon`() throws {
        let stage = try JourneyStage()
        let pids = stage.path("hangup-pids")
        let environment = try stage.configured(
            stage.backend("quiet", running: try stage.script("quiet", quietWorker(recording: pids))))
        defer { stopTheDaemon(servingIn: environment) }

        let session = try PostedClient(environment: environment, mode: "connect")
        session.post(Message.initialize)
        #expect(session.reply(to: 1, within: 30) != nil, "the daemon never served this session")
        session.post(Message.initialized)
        session.post(Message.call(id: 2, "dispatch_start", [
            "intent": "a hangup journey dispatch", "task": "be quiet",
            "backend": "quiet", "workspace": NSNull()]))
        let started = try #require(session.reply(to: 2, within: 30), "no dispatch was started")
        let id = dispatchIdentifier(in: started.text)
        #expect(!id.isEmpty, "the dispatch has no identifier: \(started.text)")

        let worker = try #require(processesRecorded(in: pids).first,
                                  "the worker never wrote its pid, so there is nothing to watch")
        defer { stopSurvivors([worker]) }
        #expect(stillRunning(worker), "the worker was not running before the hangup")

        // THE RECONNECT. A client closing its stdin is exactly what `/mcp
        // reconnect` does to the shim standing in for it.
        session.hangUp()

        Thread.sleep(forTimeInterval: 5)

        #expect(stillRunning(worker), """
            a session hung up and the daemon killed the worker it had started. The cowork \
            process is still running and still holding the pipe: nothing about this session \
            leaving means the work has to stop. This is what cost three lanes their work.
            """)

        // AND THE RECORD SAYS SO. A worker left alive under a record that reads
        // `cancelled` is a different, quieter defect.
        let seen = try attaching([
            { _ in Message.call(id: 1, "dispatch_status", ["id": id]) },
        ], environment: environment).replies[1]?.text ?? ""
        #expect(seen.contains("state: running"), """
            the record does not say the work is running after its session hung up: \(seen)
            """)
        #expect(!seen.contains("cancellation-cause: shutdown"), """
            the daemon settled a live worker's record as its own shutdown because one \
            session hung up: \(seen)
            """)
    }

    // MARK: What the reconnected session can do with the work it left running

    /// The whole of the second half, split into four claims because each is a
    /// separate way this could be half-landed. A build where a reconnected
    /// session can SEE its worker and cannot wait on it is worse than one that
    /// killed the worker outright: the work survives and nothing can collect it.

    @Test func `a reconnected session lists the work it started before the hangup`() throws {
        let stage = try JourneyStage()
        let pids = stage.path("list-pids")
        let base = try stage.configured(
            stage.backend("quiet", running: try stage.script("quiet", quietWorker(recording: pids))))
        let environment = session("s-reconnect-list", in: base)
        defer { stopTheDaemon(servingIn: environment) }

        let first = try connected(environment)
        let id = try started(first, ["intent": "a reconnect journey dispatch", "task": "be quiet",
                                     "backend": "quiet", "workspace": NSNull()])
        let worker = try #require(processesRecorded(in: pids).first)
        defer { stopSurvivors([worker]) }
        first.hangUp()
        Thread.sleep(forTimeInterval: 2)

        // THE RECONNECT: a new connection from the same agent session.
        let mine = try attaching([
            { _ in Message.call(id: 1, "dispatch_list", ["scope": "session"]) },
        ], environment: environment).replies[1]?.text ?? ""

        #expect(mine.contains(id), """
            a session reconnected and could not see the work it had started itself. Its worker \
            is still running and nothing it can ask names it: \(mine)
            """)
    }

    @Test func `a reconnected session reads the status of its own running work`() throws {
        let stage = try JourneyStage()
        let pids = stage.path("status-pids")
        let base = try stage.configured(
            stage.backend("quiet", running: try stage.script("quiet", quietWorker(recording: pids))))
        let environment = session("s-reconnect-status", in: base)
        defer { stopTheDaemon(servingIn: environment) }

        let first = try connected(environment)
        let id = try started(first, ["intent": "a reconnect journey dispatch", "task": "be quiet",
                                     "backend": "quiet", "workspace": NSNull()])
        let worker = try #require(processesRecorded(in: pids).first)
        defer { stopSurvivors([worker]) }
        first.hangUp()
        Thread.sleep(forTimeInterval: 2)

        let seen = try attaching([
            { _ in Message.call(id: 1, "dispatch_status", ["id": id]) },
        ], environment: environment).replies[1]?.text ?? ""

        #expect(seen.contains("state: running"), """
            a reconnected session was told its own live work was not running: \(seen)
            """)
    }

    /// **THE ONE MOST LIKELY TO HAVE BEEN GOT WRONG.** `dispatch_wait` blocks on
    /// settlement, and a registry wakes its waiters from inside itself. A build
    /// that moved a hung-up session's guardians into some OTHER registry would
    /// pass every test above and hang here for the whole timeout, because the
    /// settlement would wake waiters in the registry the guardian had left.
    @Test func `a reconnected session waits on its own work and is woken when it ends`() throws {
        let stage = try JourneyStage()
        let pids = stage.path("wait-pids")
        // Long enough to still be running at the reconnect, short enough that a
        // wait which really is woken returns well inside its limit.
        let worker = """
            printf '%s\\n' "$$" > '\(stage.path("wait-pids"))'
            sleep 6
            printf 'THE WORKER FINISHED\\n'
            """
        let base = try stage.configured(
            stage.backend("sleeper", running: try stage.script("sleeper", worker)))
        let environment = session("s-reconnect-wait", in: base)
        defer { stopTheDaemon(servingIn: environment) }

        let first = try connected(environment)
        let id = try started(first, ["intent": "a reconnect journey dispatch", "task": "sleep",
                                     "backend": "sleeper", "workspace": NSNull()])
        let running = try #require(processesRecorded(in: pids).first)
        defer { stopSurvivors([running]) }
        first.hangUp()
        Thread.sleep(forTimeInterval: 1)
        #expect(stillRunning(running), "the worker was gone before the wait, so this proves nothing")

        let began = Date()
        let waited = try attaching([
            { _ in Message.call(id: 1, "dispatch_wait", ["id": id, "timeout_seconds": 45]) },
        ], environment: environment).replies[1]?.text ?? ""
        let took = Date().timeIntervalSince(began)

        #expect(waited.contains("state: succeeded"), """
            a reconnected session waited on its own work and was not told how it ended: \(waited)
            """)
        // WOKEN rather than timed out. A wait released by its own ceiling would
        // also come back holding a settled record, so the time is what separates
        // "the settlement reached this waiter" from "the limit ran out".
        #expect(took < 40, """
            the wait was released by its own ceiling rather than by the settlement, so the \
            settlement never reached a waiter in the reconnected session's registry: \(took)s
            """)
        #expect(!waited.contains("wait-limit-elapsed"),
                "the wait reported its own ceiling as the reason it returned: \(waited)")
    }

    @Test func `a reconnected session can cancel the work it left running`() throws {
        let stage = try JourneyStage()
        let pids = stage.path("cancel-pids")
        let base = try stage.configured(
            stage.backend("quiet", running: try stage.script("quiet", quietWorker(recording: pids))))
        let environment = session("s-reconnect-cancel", in: base)
        defer { stopTheDaemon(servingIn: environment) }

        let first = try connected(environment)
        let id = try started(first, ["intent": "a reconnect journey dispatch", "task": "be quiet",
                                     "backend": "quiet", "workspace": NSNull()])
        let worker = try #require(processesRecorded(in: pids).first)
        defer { stopSurvivors([worker]) }
        first.hangUp()
        Thread.sleep(forTimeInterval: 2)
        #expect(stillRunning(worker), "the worker was gone before the cancel")

        let cancelled = try attaching([
            { _ in Message.call(id: 1, "dispatch_cancel", ["id": id]) },
        ], environment: environment).replies[1]?.text ?? ""

        #expect(cancelled.contains("state: cancelled"), """
            a reconnected session could not stop the work it had started itself: \(cancelled)
            """)
        #expect(allGone([worker], within: 10),
                "the run was reported as cancelled and the worker is still going")
    }

    // MARK: One session leaving is not another's business

    @Test func `one session hanging up leaves another session's work alone`() throws {
        let stage = try JourneyStage()
        let leaving = stage.path("two-leaving-pids")
        let staying = stage.path("two-staying-pids")
        let base = try stage.configured(
            stage.backend("leaver", running: try stage.script("leaver", quietWorker(recording: leaving)))
                + stage.backend("stayer", running: try stage.script("stayer", quietWorker(recording: staying))))
        let one = session("s-two-one", in: base)
        let other = session("s-two-other", in: base)
        defer { stopTheDaemon(servingIn: one) }

        let first = try connected(one)
        let mine = try started(first, ["intent": "the leaving session's dispatch", "task": "be quiet",
                                       "backend": "leaver", "workspace": NSNull()])
        let second = try connected(other)
        defer { second.stop() }
        let theirs = try started(second, ["intent": "the staying session's dispatch", "task": "be quiet",
                                          "backend": "stayer", "workspace": NSNull()])

        let leavingWorker = try #require(processesRecorded(in: leaving).first)
        let stayingWorker = try #require(processesRecorded(in: staying).first)
        defer { stopSurvivors([leavingWorker, stayingWorker]) }

        first.hangUp()
        Thread.sleep(forTimeInterval: 5)

        #expect(stillRunning(stayingWorker), """
            one session hanging up killed a DIFFERENT session's worker — the daemon is not \
            keeping sessions apart at all
            """)
        #expect(stillRunning(leavingWorker), "the hung-up session's own worker was killed")

        // AND THE STILL-ATTACHED SESSION CANNOT SEE THE OTHER'S WORK. Two
        // sessions sharing a registry would pass every survival test above and
        // have quietly destroyed the answer to "what is MY session running".
        second.post(Message.call(id: 3, "dispatch_list", ["scope": "session"]))
        let listed = try #require(second.reply(to: 3, within: 30)).text
        #expect(listed.contains(theirs), "a session could not see the work it had just started")
        #expect(!listed.contains(mine), """
            one session was handed another session's work under `scope: session`: \(listed)
            """)
    }

    // MARK: The departure that really does end everything

    /// **THE RULE THAT IS NOT CHANGING, and it had to be built to be true.**
    ///
    /// A bare `SIGTERM` used to kill the daemon with no Swift running at all, so
    /// every worker it held survived orphaned under a record still reading
    /// `running` — `cancelled.shutdown` on a daemon departure was only ever
    /// being written by the hangup defect this suite removes. Taking the hangup
    /// away without a handler would have left the daemon with no honest
    /// departure, so the handler is part of the same change.
    ///
    /// It runs against a HUNG-UP session's worker deliberately: that is the
    /// worker the daemon now holds on nobody's behalf, and the one a careless
    /// fix would forget.
    @Test func `the daemon leaving ends even a hung-up session's worker`() throws {
        let stage = try JourneyStage()
        let pids = stage.path("daemon-stop-pids")
        let base = try stage.configured(
            stage.backend("quiet", running: try stage.script("quiet", quietWorker(recording: pids))))
        let environment = session("s-daemon-stop", in: base)

        let first = try connected(environment)
        let id = try started(first, ["intent": "a daemon-stop journey dispatch", "task": "be quiet",
                                     "backend": "quiet", "workspace": NSNull()])
        let worker = try #require(processesRecorded(in: pids).first)
        defer { stopSurvivors([worker]) }
        first.hangUp()
        Thread.sleep(forTimeInterval: 2)
        #expect(stillRunning(worker), "the worker was gone before the daemon was stopped")

        stopTheDaemon(servingIn: environment)

        #expect(allGone([worker], within: 15), """
            the daemon was stopped and the worker it was holding is still running. A daemon that \
            leaves takes its workers with it — that is the one departure that really does end \
            them, and it is what makes `mayLeave` mean anything.
            """)

        // AND THE RECORD SAYS WHO DID IT. A worker killed with nothing written
        // down leaves a caller reading `running` for work that is dead.
        let seen = try attaching([
            { _ in Message.call(id: 1, "dispatch_status", ["id": id]) },
        ], environment: environment).replies[1]?.text ?? ""
        defer { stopTheDaemon(servingIn: environment) }
        #expect(seen.contains("cancellation-cause: shutdown"), """
            the daemon ended this worker and the record does not say the shutdown did it: \(seen)
            """)
    }

    // MARK: A conversation waiting for a person

    /// **A TURN NOBODY WILL ANSWER IS THE THING TO AVOID, and survival is what
    /// stops it being one.**
    ///
    /// Before this change the question was academic: the hangup ended the
    /// conversation along with everything else. Now the honest answer is that
    /// the conversation stays, because the session that owns it can come back
    /// and answer it — which this pins by actually answering it after a
    /// reconnect. Ending it by name at the hangup would throw away a live
    /// conversation whose caller is three seconds from returning.
    ///
    /// What stops it waiting FOR EVER is the bound the row already declares.
    /// `input_wait` runs in `awaiting_input` and ends the conversation by name,
    /// as `timed_out` against that limit rather than the turn's — a human is
    /// slow, not a hang. That is pinned below too, because "it is answerable"
    /// is only half an answer if nothing ever calls time.
    @Test func `a conversation awaiting input survives the hangup and is answered after it`()
        throws {
        let stage = try JourneyStage()
        let base = try stage.configured(stage.interactiveBackend(
            "talker", running: try stage.script("talker", echoingSessionWorker)))
        let environment = session("s-conversation", in: base)
        defer { stopTheDaemon(servingIn: environment) }

        let first = try connected(environment)
        let id = try started(first, ["intent": "a conversation journey dispatch",
                                     "task": "talk", "backend": "talker",
                                     "workspace": NSNull(), "interactive": true])
        first.post(Message.call(id: 3, "dispatch_wait", ["id": id, "timeout_seconds": 30]))
        let waiting = try #require(first.reply(to: 3, within: 40)).text
        #expect(waiting.contains("state: awaiting_input"), """
            the conversation never reached `awaiting_input`, so there is no waiting turn to test \
            the hangup against: \(waiting)
            """)

        first.hangUp()
        Thread.sleep(forTimeInterval: 3)

        // ANSWERED BY THE SESSION THAT CAME BACK. This is the whole claim: a
        // turn waiting for a person is not a turn nobody will answer, because
        // the person can reconnect.
        let answered = try attaching([
            { _ in Message.call(id: 1, "dispatch_reply", ["id": id, "reply": "HELLO AGAIN"]) },
        ], environment: environment).replies[1]?.text ?? ""

        #expect(!answered.contains("isError"), "the reply was refused: \(answered)")
        #expect(answered.contains("turn"), """
            a conversation waiting for its caller was thrown away when that caller's connection \
            dropped, so a reconnect could not answer it: \(answered)
            """)
        let cancelled = try attaching([
            { _ in Message.call(id: 1, "dispatch_cancel", ["id": id]) },
        ], environment: environment).replies[1]?.text ?? ""
        _ = cancelled
    }

    @Test func `a conversation nobody comes back to ends at its own input bound`() throws {
        // THE OTHER HALF. "It is answerable" is only half an answer if nothing
        // ever calls time on a conversation whose session never returns. The
        // row's own `input_wait` is what does, and it ends the run against THAT
        // limit rather than the turn's — the distinction the three bounds exist
        // to keep.
        let stage = try JourneyStage()
        let base = try stage.configured(stage.interactiveBackend(
            "waiter", running: try stage.script("waiter", echoingSessionWorker),
            bounds: ["input_wait_seconds": 3]))
        let environment = session("s-conversation-bound", in: base)
        defer { stopTheDaemon(servingIn: environment) }

        let first = try connected(environment)
        let id = try started(first, ["intent": "an unanswered conversation", "task": "talk",
                                     "backend": "waiter", "workspace": NSNull(),
                                     "interactive": true])
        first.post(Message.call(id: 3, "dispatch_wait", ["id": id, "timeout_seconds": 30]))
        #expect(try #require(first.reply(to: 3, within: 40)).text.contains("state: awaiting_input"))

        // AND NOBODY COMES BACK.
        first.hangUp()

        let deadline = Date().addingTimeInterval(30)
        var seen = ""
        while Date() < deadline {
            seen = try attaching([
                { _ in Message.call(id: 1, "dispatch_status", ["id": id]) },
            ], environment: environment).replies[1]?.text ?? ""
            if !seen.contains("state: awaiting_input") { break }
            Thread.sleep(forTimeInterval: 1)
        }

        #expect(seen.contains("state: timed_out"), """
            a conversation whose session hung up and never returned waited for a caller for \
            ever. Its own `input_wait` bound is what has to call time: \(seen)
            """)
        #expect(seen.contains("input_wait"), """
            the conversation ended against the wrong bound — a person being slow was charged to \
            the worker as a turn that overran: \(seen)
            """)
    }
}
//: @use-case:end infra.daemon.a_session_hanging_up_keeps_the_workers_it_started
