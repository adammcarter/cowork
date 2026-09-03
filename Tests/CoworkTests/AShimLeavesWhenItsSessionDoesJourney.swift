//: @use-case:infra.daemon.a_shim_leaves_when_its_session_does
import Darwin
import Foundation
import Testing

/// The journey for `infra.daemon.a_shim_leaves_when_its_session_does`.
///
/// **Measured on the first live run, 2026-09-03.** A client closed its stdin
/// and the shim standing in for it was still alive fifteen seconds later, with
/// nobody to talk to and nobody to talk for. It half-closed its connection to
/// the daemon — correctly, that is what tells the daemon the session is over —
/// and then slept for ever, trusting the daemon to close its side and let the
/// reader exit. The daemon never does. Every session that ever connected would
/// have left a shim behind, one per session, for the life of the machine.
///
/// A shim is a session's stand-in. When the session goes, it goes.
@Suite struct AShimLeavesWhenItsSessionDoesJourney {

    @Test func aShimExitsOnceItsClientHangsUp() throws {
        let stage = try JourneyStage()
        let environment = try stage.configured(stage.backend(
            "present", running: try stage.script("present", "exit 0")))
        defer { stopTheDaemon(servingIn: environment) }

        let session = try PostedClient(environment: environment, mode: "connect")
        session.post(Message.call(id: 1, "backend_list", [:]))
        #expect(session.reply(to: 1, within: 20) != nil,
                "the shim never answered, so there is no live shim to test the ending of")
        let shim = session.processID
        #expect(kill(shim, 0) == 0, "the shim is not a process")

        session.hangUp()

        // A bounded wait, not a sleep: the claim is that the shim ENDS, and the
        // bound is what a graceful ending is allowed to cost.
        let deadline = Date().addingTimeInterval(10)
        while session.isRunning, Date() < deadline { usleep(100_000) }

        #expect(!session.isRunning, """
            the client closed its stdin and the shim is still running ten seconds later. \
            A shim is a session's stand-in; one that outlives its session is a process per \
            session, for ever, which is the leak the daemon exists to end.
            """)
    }

    /// The control, because the property above has a cheap wrong answer: a
    /// shim that exits the moment it starts passes it. The shim has to stay
    /// alive exactly as long as its session does.
    @Test func aShimStaysWhileItsSessionIsStillTalking() throws {
        let stage = try JourneyStage()
        let environment = try stage.configured(stage.backend(
            "present", running: try stage.script("present", "exit 0")))
        defer { stopTheDaemon(servingIn: environment) }

        let session = try PostedClient(environment: environment, mode: "connect")
        defer { session.stop() }
        session.post(Message.call(id: 1, "backend_list", [:]))
        #expect(session.reply(to: 1, within: 20) != nil)

        sleep(3)
        #expect(session.isRunning, "the shim left while its session was still open")

        session.post(Message.call(id: 2, "backend_list", [:]))
        #expect(session.reply(to: 2, within: 20) != nil,
                "a shim that was still a process had stopped forwarding")
    }
}
//: @use-case:end infra.daemon.a_shim_leaves_when_its_session_does
