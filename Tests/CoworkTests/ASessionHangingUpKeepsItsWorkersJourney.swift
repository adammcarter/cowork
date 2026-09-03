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
@Suite struct ASessionHangingUpKeepsItsWorkersJourney {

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
}
