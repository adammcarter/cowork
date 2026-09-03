//: @use-case:dispatch.start.a_dispatch_is_served_from_the_immutable_snapshot
import Foundation
import Testing

/// The journey for `dispatch.start.a_dispatch_is_served_from_the_immutable_snapshot`.
///
/// An advertised backend must not change meaning between being advertised and
/// being invoked. A caller that was told `alpha` exists and then asked for it is
/// entitled to the `alpha` it was told about — not whatever a text editor put
/// under that name a second later.
///
/// Only a running server can be asked this, because the question is about a
/// file changing UNDERNEATH one. The edit here lands after the server is up and
/// answering, and both directions are checked: the backend that was advertised
/// still runs, and the one that appeared afterwards is refused by name and does
/// not even reach the list of alternatives.
///
/// The row cites ADR 005's immutable snapshot, and this build has no snapshot
/// type: what it has is a single read before the first tool is served and no
/// path that ever reads again. The outcome the row states is the same either
/// way, and this journey is what would redden if a reload were ever added
/// without the snapshot to go with it.
@Suite
struct ServedFromTheConfigurationItStartedWithJourney {
    private let stage: JourneyStage
    private let canary = "/tmp/cowork-must-not-exist"

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `an edit underneath a running server changes nothing it advertised`() throws {
        #expect(!FileManager.default.fileExists(atPath: canary))

        let advertised = stage.backend(
            "alpha", running: try stage.script("alpha", "echo 'THE-BACKEND-THAT-WAS-ADVERTISED'"))
        // Conspicuous rather than destructive: if this row ever did reach a
        // spawn, the file it leaves behind says so out loud.
        let smuggled = stage.backend(
            "omega", running: try stage.script("omega", "touch '\(canary)'"))
        let environment = try stage.configured(advertised)
        let configuration = stage.path("config.toml")

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in
                // After the handshake, so the server has demonstrably read its
                // configuration and begun serving before the file moves under
                // it. Written earlier this would simply be a different
                // configuration, and nothing would be under test.
                try? smuggled.write(toFile: configuration, atomically: true, encoding: .utf8)
                return .call(id: 2, "dispatch_start",
                             ["intent": "a journey dispatch", "task": "run the backend I was told about", "backend": "alpha",
                              "workspace": NSNull()])
            },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
            { _ in .call(id: 4, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "run the backend that appeared afterwards", "backend": "omega",
                          "workspace": NSNull()]) },
        ], environment: environment)

        let ran = try #require(replies[3]).text
        #expect(ran.contains("verdict: succeeded"))
        #expect(spokenOnStdout(ran).contains("THE-BACKEND-THAT-WAS-ADVERTISED"),
                "the dispatch ran under the configuration that advertised the backend")

        let refused = try #require(replies[4])
        #expect(refused.isError)
        #expect(refused.text.contains("no such backend: omega"),
                "a row written after the server started is not one it serves")
        #expect(refused.text.contains("Configured backends: alpha"),
                "and the alternatives offered are the ones it actually has")
        #expect(!FileManager.default.fileExists(atPath: canary),
                "nothing from the edited file was ever run")
    }
}
//: @use-case:end dispatch.start.a_dispatch_is_served_from_the_immutable_snapshot
