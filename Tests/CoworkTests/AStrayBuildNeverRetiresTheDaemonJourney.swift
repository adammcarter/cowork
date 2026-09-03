//: @use-case:infra.daemon.a_stray_build_is_refused_and_retires_nothing
import Darwin
import Foundation
import Testing

/// A build that is not the install is refused by name, and the daemon goes on
/// serving everybody else.
///
/// **Measured 2026-09-03, 23:21.** Two debug builds run from worktrees against
/// the machine's own configuration connected to the installed daemon. Each was
/// "a different build", so the daemon retired — under three hour-long workers —
/// and every session on the machine waited behind them. A different build is
/// only a new install when it sits where this daemon's binary sits.
@Suite struct AStrayBuildNeverRetiresTheDaemonJourney {

    @Test func `a build from somewhere else is refused and the daemon keeps serving`() throws {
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

        // A STRAY: a different build from a path that is not the install.
        let wire = ANewBuildWaitsForRunningWorkJourney()
        let answer = try #require(wire.greeting(
            atSocketIn: run, fingerprint: "a-debug-build-from-a-worktree",
            executablePath: "/somewhere/else/.build/debug/cowork", environment: environment))
        #expect(answer.contains("refused"), "a stray build was not refused: \(answer)")
        #expect(answer.contains("different build"), "\(answer)")

        // AND NOTHING RETIRED: the socket is still there, the daemon is the same
        // one, and the next session is served by it.
        var status = stat()
        #expect(stat(run.appendingPathComponent("cowork.sock").path, &status) == 0,
                "a stray build retired the daemon: its socket is gone")
        let next = try PostedClient(environment: environment, mode: "connect")
        defer { next.stop() }
        next.post(Message.call(id: 1, "dispatch_list", ["scope": "global"]))
        #expect(next.reply(to: 1, within: 20) != nil, "the daemon stopped serving after a stray")
        #expect(try #require(daemonProcess(in: run)) == daemon,
                "a stray build replaced the daemon")
    }

    /// A hello with no path at all — a shim written before the path existed —
    /// is a stray too. Absence never reads as "the install".
    @Test func `a hello that says no path is not the install either`() throws {
        let stage = try JourneyStage()
        let environment = try stage.configured(stage.backend(
            "quick", running: try stage.script("quick", "#!/bin/sh\necho done\n")))
        defer { stopTheDaemon(servingIn: environment) }

        let session = try PostedClient(environment: environment, mode: "connect")
        defer { session.stop() }
        session.post(Message.call(id: 1, "dispatch_list", ["scope": "global"]))
        _ = try #require(session.reply(to: 1, within: 20))
        let run = daemonRunDirectory(besidesConfigurationAt: environment["COWORK_CONFIG"]!)

        let answer = try #require(ANewBuildWaitsForRunningWorkJourney().greeting(
            atSocketIn: run, fingerprint: "a-different-build", environment: environment))
        #expect(answer.contains("refused"), "\(answer)")
        var status = stat()
        #expect(stat(run.appendingPathComponent("cowork.sock").path, &status) == 0)
    }
}
//: @use-case:end infra.daemon.a_stray_build_is_refused_and_retires_nothing
