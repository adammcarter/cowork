//: @use-case:infra.daemon.a_configuration_edit_reaches_the_next_session
import Foundation
import Testing

/// The journey for `infra.daemon.a_configuration_edit_reaches_the_next_session`.
///
/// A configuration change used to reach nothing that was already running: seven
/// servers on one machine, each holding the snapshot it started with, and a
/// person expected to know to restart every client. One cowork means the file is
/// read again for every session that attaches — which is most of the reason to
/// have one at all.
///
/// The other half is what happens when the file is HALF TYPED. A daemon that
/// died of a bad edit, or replaced six sessions' snapshot with it, would make
/// editing a configuration dangerous. So the last one that loaded keeps serving
/// and the session that met the broken file is told by name.
@Suite struct AConfigurationEditReachesTheNextSessionJourney {
    /// AN EDIT REACHES THE NEXT SESSION. It is the whole reason to have a daemon
    /// rather than seven servers: a change to the configuration used to reach
    /// nothing that was already running, and a person had to know to restart
    /// every client on the machine.
    @Test func aConfigurationEditReachesTheNextSessionToAttach() throws {
        let stage = try JourneyStage()
        let environment = try stage.configured(
            stage.backend("first", running: try stage.script("first", "#!/bin/sh\necho done\n")))
        defer { stopTheDaemon(servingIn: environment) }

        let before = try attaching([{ _ in Message.call(id: 1, "backend_list", [:]) }],
                                   environment: environment)
        #expect((before.replies[1]?.text ?? "").contains("first"))

        // The user edits their configuration while cowork is running, which is
        // the ordinary case rather than an exotic one.
        _ = try stage.configured(
            stage.backend("first", running: try stage.script("first", "#!/bin/sh\necho done\n"))
            + stage.backend("second", running: try stage.script("second", "#!/bin/sh\necho done\n")))

        let after = try attaching([{ _ in Message.call(id: 1, "backend_list", [:]) }],
                                  environment: environment)
        #expect((after.replies[1]?.text ?? "").contains("second"),
                "a configuration edit did not reach the session that attached after it — which is the entire reason one cowork is better than seven")
    }

    /// A CONFIGURATION THAT WILL NOT LOAD DOES NOT TAKE ANYBODY DOWN.
    ///
    /// A file being edited is not a reason to stop serving five other sessions,
    /// and it is not a reason to replace a snapshot they are running under
    /// either. The session that meets it is told BY NAME and served from the
    /// last configuration that loaded.
    @Test func abrokenConfigurationIsSaidByNameWhileTheLastGoodOneKeepsServing() throws {
        let stage = try JourneyStage()
        let environment = try stage.configured(
            stage.backend("good", running: try stage.script("good", "#!/bin/sh\necho done\n")))
        defer { stopTheDaemon(servingIn: environment) }

        // One session first, so there IS a last good snapshot and a daemon
        // holding it.
        _ = try attaching([{ _ in Message.call(id: 1, "backend_list", [:]) }],
                          environment: environment)

        try "this is not toml [[[\n".write(
            toFile: environment["COWORK_CONFIG"]!, atomically: true, encoding: .utf8)

        let after = try attaching([{ _ in Message.call(id: 1, "backend_list", [:]) }],
                                  environment: environment)
        #expect((after.replies[1]?.text ?? "").contains("good"),
                "a half-typed configuration took a backend away from a session that was told nothing about it")
        #expect(after.standardError.contains("last configuration that loaded"),
                "a session was served from a stale snapshot and never told")
    }
}
//: @use-case:end infra.daemon.a_configuration_edit_reaches_the_next_session
