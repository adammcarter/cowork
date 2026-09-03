//: @use-case:session.a_live_session_keeps_the_driver_it_started_with
import Foundation
import Testing

/// The journey for `session.a_live_session_keeps_the_driver_it_started_with`.
///
/// The same discipline as the configuration snapshot, one layer down. A
/// dispatch freezes the driver it selected — identifier, version and
/// compatibility fingerprint — so a configuration reload cannot change a live
/// session's protocol underneath it.
///
/// **This needs TWO PROCESSES, and the first draft of it did not have them.**
/// `main.swift` reads configuration once into a `let`; a resident cowork never
/// looks at the file again. So rewriting the file underneath ONE server is
/// observationally inert, and every assertion about "the frozen driver" was
/// equally satisfied by a build that froze nothing at all and re-derived the
/// driver from its own process-wide value on every reply. The freeze is only
/// visible where the two can DISAGREE: a second cowork, born under a
/// configuration selecting a different driver, asked to manage a session that
/// was launched under the first.
///
/// It also settles where the driver is visible, deliberately rather than
/// incidentally. `capabilities` reports **the snapshot its server was born
/// with** — as it already does for every other fact, which is what
/// `configuration-snapshot-revision` exists to say — so process A goes on
/// naming the reviewed driver after the file has changed, and process B names
/// what B was born with. `status` reports what the DISPATCH froze, which is
/// neither of those and is the same from both. `list` reports none of it.
@Suite
struct TheFrozenDriverOutlivesItsConfigurationJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private func configuredEnvironment() throws -> [String: String] {
        try stage.configured(stage.interactiveBackend(
            "frozen", running: try stage.script("frozen", echoingSessionWorker)))
    }

    /// What a second cowork, born after the file changed, could see and do.
    private final class SeenAlongside: @unchecked Sendable {
        var status: String?
        var refusedReply: [String: Any]?
        var capabilities: String?
    }

    /// Open a session under a reviewed driver, rewrite the file to select one
    /// nobody reviewed, then start a SECOND cowork over the same records root —
    /// while the first is still holding the worker — and ask it to take over.
    private func aSecondCoworkBornUnderADifferentDriver() throws
        -> ([Int: [String: Any]], SeenAlongside) {
        let environment = try configuredEnvironment()
        let stage = self.stage
        let alongside = SeenAlongside()

        let held = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("turn one"), "backend": "frozen",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in
                let id = dispatched(replies, at: 2)
                // The file now selects a driver no reviewed registry holds.
                // Process A must not notice; process B is born knowing nothing
                // else.
                try? stage.interactiveBackend(
                    "frozen", running: stage.script("frozen", echoingSessionWorker),
                    driver: unreviewedDriver)
                    .write(toFile: stage.path("config.toml"), atomically: true, encoding: .utf8)

                let second = try? ask([
                    .initialize, .initialized,
                    .call(id: 2, "dispatch_status", ["id": id]),
                    .call(id: 3, "dispatch_reply", ["id": id, "expected_turn_id": 1,
                                           "message": sessionPayload("from a stranger")]),
                    .call(id: 4, "backend_list", [:]),
                ], environment: environment)
                alongside.status = second?[2]?.text
                alongside.refusedReply = second?[3]
                alongside.capabilities = second?[4]?.text

                return .call(id: 4, "backend_list", [:])
            },
            { replies in .call(id: 5, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": sessionPayload("turn two")]) },
            { replies in .call(id: 6, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { _ in .call(id: 7, "dispatch_list", ["scope": "global"]) },
        ], environment: environment)
        return (held, alongside)
    }

    @Test func `status names the driver this dispatch actually froze`() throws {
        let (held, _) = try aSecondCoworkBornUnderADifferentDriver()
        let live = try #require(held[3]).text

        #expect(fact("session-driver", in: live) == sessionDriver,
                "which protocol this worker is speaking, in words a person reads. \(live)")
        #expect(states("session-driver-version", in: live),
                "a mutable name alone cannot say which reviewed version was frozen. \(live)")
        #expect(states("session-driver-fingerprint", in: live),
                "and the fingerprint is what proves exact compatibility. \(live)")
    }

    @Test func `a second cowork reads the frozen driver off the record, not out of its own file`()
        throws {
        // The disagreement that makes the freeze observable. B's configuration
        // says `acme-repl-v9` and B has never heard of this session — so a build
        // that answered from its own snapshot says so here, and one that answers
        // from the record says what was frozen.
        let (held, alongside) = try aSecondCoworkBornUnderADifferentDriver()
        let frozen = fact("session-driver-fingerprint", in: try #require(held[3]).text)
        let read = try #require(alongside.status, "the second cowork answered nothing")

        #expect(frozen != nil, "nothing was frozen at all")
        #expect(fact("session-driver", in: read) == sessionDriver,
                "B reports the driver the DISPATCH holds, not the one B holds. \(read)")
        #expect(fact("session-driver-fingerprint", in: read) == frozen,
                "byte for byte the same fingerprint, from a process that never had it. \(read)")
        #expect(!read.contains(unreviewedDriver),
                "B's own configuration is not what a session is managed under. \(read)")
    }

    @Test func `a second cowork that cannot supply the frozen driver refuses rather than reframes`()
        throws {
        // Obligation 26, and the failure it prevents is quiet: B frames turn 2
        // under `acme-repl-v9`, the worker is speaking `cowork-session-v1`, and
        // what arrives is a message nobody sent. Refusing by name is the only
        // answer that leaves the conversation intact.
        let (_, alongside) = try aSecondCoworkBornUnderADifferentDriver()
        let refused = try #require(alongside.refusedReply, "the second cowork answered nothing")

        #expect(refused.isError, "B took over a protocol it cannot speak. \(refused.text)")
        #expect(refused.text.hasPrefix("refused: "), "\(refused.text)")
        #expect(!refused.text.contains("no such tool"),
                "the unknown-tool arm proves nothing about a driver. \(refused.text)")
        #expect(refused.text.contains(sessionDriver),
                "and it names the driver it could not supply. \(refused.text)")
    }

    @Test func `the session goes on being managed by the process that froze it`() throws {
        let (held, _) = try aSecondCoworkBornUnderADifferentDriver()
        let before = fact("session-driver-fingerprint", in: try #require(held[3]).text)
        let admitted = try #require(held[5])
        let after = try #require(held[6]).text

        #expect(!admitted.isError,
                "A's reply still lands, under the driver A froze. \(admitted.text)")
        #expect(fact("session-driver-fingerprint", in: after) == before,
                "and the fingerprint did not move when the file did. \(after)")
        // The record and not the transcript: the session is still live, so
        // `output` is honestly `pending` and there is nothing echoed to count
        // yet. That A's turn 2 was really taken is what `last-successful-turn`
        // says, and it says it about the driver A froze.
        #expect(fact("last-successful-turn", in: after) == "2",
                "the worker took the turn A framed for it. \(after)")
    }

    @Test func `capabilities answers from the snapshot its server was born with`() throws {
        // Deliberate, not incidental. Matrix 27 says `capabilities` shows the
        // CONFIGURED driver — and "configured" means the snapshot this server
        // holds, which is the rule `configuration-snapshot-revision` already
        // states for every other fact on that surface. So the two processes
        // answer differently on purpose, and neither re-reads the file.
        let (held, alongside) = try aSecondCoworkBornUnderADifferentDriver()
        let born = try #require(held[4]).text
        let later = try #require(alongside.capabilities, "the second cowork answered nothing")

        #expect(born.contains(sessionDriver),
                "A was born under the reviewed driver and still says so. \(born)")
        #expect(fact("interactive", in: born) == "declared_unverified",
                "a configured row is a declaration; a look is never a handshake. \(born)")
        #expect(fact("resume", in: born) == "not_declared",
                "and resume is a separate fact: one never implies the other. \(born)")
        #expect(later.contains(unreviewedDriver),
                "B was born after the change and says what B holds. \(later)")
    }

    @Test func `the fingerprint carries no task text and no configured secret`() throws {
        let (held, _) = try aSecondCoworkBornUnderADifferentDriver()
        let live = try #require(held[3]).text
        let fingerprint = try #require(fact("session-driver-fingerprint", in: live), "\(live)")

        #expect(!fingerprint.contains("SESSION JOURNEY"),
                "it proves protocol equality, not what anyone was asked to do. \(fingerprint)")
        #expect(!fingerprint.contains("/bin/sh"),
                "and it is not a rendering of free-form configuration. \(fingerprint)")
    }

    @Test func `list stays an orientation summary and absorbs none of it`() throws {
        let (held, _) = try aSecondCoworkBornUnderADifferentDriver()
        let page = ListedPage(try #require(held[7]))

        #expect(page.rows.count == 1, "one session exists to summarise. \(page.raw)")
        #expect(!page.raw.contains("session-driver-fingerprint"),
                "a row is a summary; this is a detail about one dispatch. \(page.raw)")
        #expect(!page.raw.contains(sessionPayload("turn two")),
                "and the orientation surface never leaks a caller's message. \(page.raw)")
    }
}
//: @use-case:end session.a_live_session_keeps_the_driver_it_started_with
