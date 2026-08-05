import Foundation
import Testing

/// The journey for `session.a_live_session_keeps_the_driver_it_started_with`.
///
/// The same discipline as the configuration snapshot, one layer down. A
/// dispatch freezes the driver it selected — identifier, version and
/// compatibility fingerprint — so a configuration reload cannot change a live
/// session's protocol underneath it. Without the freeze, `reply` would frame a
/// message under whatever the file says NOW and hand it to a worker that was
/// launched speaking something else.
///
/// It also settles where the driver is allowed to be visible, which is a
/// judgement rather than a leak: `capabilities` shows what is CONFIGURED,
/// `status` shows what one dispatch actually FROZE, and `list` shows neither —
/// a row is an orientation summary and this is a detail about one dispatch.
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

    /// Rewrite the configuration file underneath a running session, then keep
    /// talking to it. The file the server started from is gone; the protocol it
    /// froze is not.
    private func rewritingTheFileMidSession() throws -> [Int: [String: Any]] {
        let environment = try configuredEnvironment()
        // Bound to a local so the steps capture a value rather than the suite.
        let stage = self.stage
        return try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": sessionPayload("turn one"), "backend": "frozen",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { _ in
                // The file now selects a driver nobody reviewed and a different
                // executable. Nothing about the live session may notice.
                try? stage.interactiveBackend(
                    "frozen", running: stage.script("frozen", echoingSessionWorker),
                    driver: unreviewedDriver)
                    .write(toFile: stage.path("config.toml"), atomically: true, encoding: .utf8)
                return .call(id: 4, "capabilities", [:])
            },
            { replies in .call(id: 5, "reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": sessionPayload("turn two")]) },
            { replies in .call(id: 6, "wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { _ in .call(id: 7, "list", [:]) },
        ], environment: environment)
    }

    @Test func `status names the driver this dispatch actually froze`() throws {
        let replies = try rewritingTheFileMidSession()
        let live = try #require(replies[3]).text

        #expect(fact("session-driver", in: live) == sessionDriver,
                "which protocol this worker is speaking, in words a person reads. \(live)")
        #expect(states("session-driver-version", in: live),
                "a mutable name alone cannot say which reviewed version was frozen. \(live)")
        #expect(states("session-driver-fingerprint", in: live),
                "and the fingerprint is what proves exact compatibility. \(live)")
    }

    @Test func `the frozen fingerprint does not move when the file underneath it does`() throws {
        let replies = try rewritingTheFileMidSession()
        let before = fact("session-driver-fingerprint", in: try #require(replies[3]).text)
        let after = try #require(replies[6]).text

        #expect(before != nil, "nothing was frozen at all")
        #expect(fact("session-driver-fingerprint", in: after) == before,
                "a reload cannot reinterpret a session already being spoken. \(after)")
        #expect(fact("session-driver", in: after) == sessionDriver,
                "and certainly not swap it for one nobody reviewed. \(after)")
    }

    @Test func `a reply still lands under the driver the session was launched with`() throws {
        let replies = try rewritingTheFileMidSession()
        let admitted = try #require(replies[5])
        let after = try #require(replies[6]).text

        #expect(!admitted.isError,
                "the frozen driver is what frames turn 2, not the file. \(admitted.text)")
        #expect(framesEchoed(after).count == 2,
                "and the worker received it whole. \(after)")
    }

    @Test func `the fingerprint carries no task text and no configured secret`() throws {
        let replies = try rewritingTheFileMidSession()
        let live = try #require(replies[3]).text
        let fingerprint = try #require(fact("session-driver-fingerprint", in: live))

        #expect(!fingerprint.contains("SESSION JOURNEY"),
                "it proves protocol equality, not what anyone was asked to do. \(fingerprint)")
        #expect(!fingerprint.contains("/bin/sh"),
                "and it is not a rendering of free-form configuration. \(fingerprint)")
    }

    @Test func `list stays an orientation summary and absorbs none of it`() throws {
        let replies = try rewritingTheFileMidSession()
        let page = ListedPage(try #require(replies[7]))

        #expect(!page.raw.contains("session-driver-fingerprint"),
                "a row is a summary; this is a detail about one dispatch. \(page.raw)")
        #expect(!page.raw.contains(sessionPayload("turn two")),
                "and the orientation surface never leaks a caller's message. \(page.raw)")
        #expect(page.rows.first?["state"] == "awaiting_input",
                "what it DOES carry is the live state, which its filter must accept. \(page.raw)")
    }

    @Test func `capabilities reports the configured driver as declared and unverified`() throws {
        let replies = try rewritingTheFileMidSession()
        let seen = try #require(replies[4]).text

        #expect(fact("interactive", in: seen) == "declared_unverified",
                "a configured row is a declaration; a look is never a handshake. \(seen)")
        #expect(fact("resume", in: seen) == "not_declared",
                "and resume is a separate fact: one never implies the other. \(seen)")
        #expect(seen.contains(sessionDriver),
                "with the driver identity the declaration rests on. \(seen)")
    }
}
