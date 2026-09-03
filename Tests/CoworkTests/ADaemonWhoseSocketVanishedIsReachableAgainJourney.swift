//: @use-case:infra.daemon.a_daemon_whose_socket_vanished_is_reachable_again
import Darwin
import Foundation
import Testing

/// A daemon whose socket path goes missing under it binds it again.
///
/// The path can go missing because a predecessor — one built before it learned
/// to let go at retirement — unlinks `cowork.sock` by name on its way out,
/// hours after a successor took the path. Without this, the successor would be
/// alive, holding the lock, and unreachable: every shim would find no socket,
/// start a daemon, lose the lock, and spin. The daemon itself is the only thing
/// awake to notice, so it is the daemon that puts the path back.
@Suite struct ADaemonWhoseSocketVanishedIsReachableAgainJourney {

    @Test func `the path is put back and the next session finds the same daemon`() throws {
        let stage = try JourneyStage()
        let environment = try stage.configured(stage.backend(
            "quick", running: try stage.script("quick", "#!/bin/sh\necho done\n")))
        defer { stopTheDaemon(servingIn: environment) }

        let session = try PostedClient(environment: environment, mode: "connect")
        defer { session.stop() }
        session.post(Message.call(id: 1, "dispatch_list", ["scope": "global"]))
        _ = try #require(session.reply(to: 1, within: 20))
        let run = daemonRunDirectory(besidesConfigurationAt: environment["COWORK_CONFIG"]!)
        let daemon = try #require(daemonProcess(in: run))
        let path = run.appendingPathComponent("cowork.sock").path

        // THE PATH VANISHES, as a departing predecessor makes it vanish.
        #expect(unlink(path) == 0)

        // AND IS BACK within a few beats of the daemon's watch.
        var status = stat()
        var back = false
        for _ in 0..<20 where !back {
            usleep(250_000)
            back = stat(path, &status) == 0
        }
        #expect(back, "the daemon never noticed its socket path had gone")

        // The next session reaches THE SAME daemon — no second one was started.
        let next = try PostedClient(environment: environment, mode: "connect")
        defer { next.stop() }
        next.post(Message.call(id: 1, "dispatch_list", ["scope": "global"]))
        #expect(next.reply(to: 1, within: 20) != nil, "the daemon was unreachable on its rebound path")
        #expect(try #require(daemonProcess(in: run)) == daemon, "a second daemon was started")
        #expect(kill(daemon, 0) == 0)
    }
}
//: @use-case:end infra.daemon.a_daemon_whose_socket_vanished_is_reachable_again
