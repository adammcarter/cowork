import Foundation
import Testing

/// The journey for `session.interactive_is_refused_unless_a_reviewed_driver_owns_it`.
///
/// The rule the whole design turns on, and it is ADR 007 clause 5's shape
/// exactly:
///
///     ✘ the row DECLARES its framing      configuration that can define a
///                                         protocol can define success, and
///                                         configuration that can define
///                                         success can lie
///     ✔ the row SELECTS a reviewed driver configuration authors nothing
///
/// So there are two failures to prevent and they are different. One is a
/// backend that cannot hold a conversation being allowed to try. The other is
/// a backend being allowed to bring its own protocol — the escape hatch this
/// abstraction becomes the moment a delimiter, a regex, a completion string or
/// a success rule can arrive through a file.
@Suite
struct InteractiveNeedsAReviewedDriverJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    // MARK: A backend that never claimed to hold a conversation

    @Test func `interactive dispatch to a one-shot backend is refused by name`() throws {
        #expect(canaryIsAbsent)
        let environment = try stage.configured(stage.oneShotBackend(
            "quiet", running: try stage.script("quiet", slurpingOneShotWorker(
                writingTo: stage.path("quiet-received")))))

        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": sessionPayload("a conversation this row cannot hold"),
                          "backend": "quiet", "workspace": NSNull(), "interactive": true]) },
            { _ in .call(id: 3, "list", [:]) },
        ], environment: environment)

        let refused = try #require(replies[2])
        #expect(refused.isError,
                "ADR 016 clause 4 refuses an unsupported operation by name. \(refused.text)")
        #expect(refused.text.hasPrefix("refused: "), "\(refused.text)")
        #expect(refused.text.contains("interactive"),
                "and it says which operation this row cannot do. \(refused.text)")
        #expect(ListedPage(try #require(replies[3])).rows.isEmpty,
                "refused BEFORE record creation and before launch, so nothing exists")
        #expect(canaryIsAbsent)
    }

    @Test func `the same backend still works one-shot`() throws {
        // The refusal above narrows nothing else. A backend without a reviewed
        // session driver is an ordinary backend, and the spike's finding C is
        // why it must stay that way: a one-shot worker that slurps its stdin
        // waits for ever if the pipe is held open for it.
        let received = stage.path("quiet-received")
        let environment = try stage.configured(stage.oneShotBackend(
            "quiet", running: try stage.script("quiet", slurpingOneShotWorker(writingTo: received))))

        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": sessionPayload("an ordinary one-shot task"),
                          "backend": "quiet", "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
        ], environment: environment)

        let ended = try #require(replies[3]).text
        #expect(fact("state", in: ended) == "succeeded",
                "the EOF is part of the one-shot contract and it still arrives. \(ended)")
        let slurped = (try? String(contentsOfFile: received, encoding: .utf8)) ?? ""
        #expect(slurped.contains(sessionPayload("an ordinary one-shot task")),
                "and the whole task reached it. \(slurped)")
    }

    // MARK: A driver nobody reviewed

    @Test func `a session row naming an unreviewed driver is refused, naming the driver`() throws {
        #expect(canaryIsAbsent)
        let environment = try stage.configured(stage.interactiveBackend(
            "pretender", running: try stage.script("pretender", echoingSessionWorker),
            driver: unreviewedDriver))

        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": sessionPayload("a driver nobody reviewed"),
                          "backend": "pretender", "workspace": NSNull(),
                          "interactive": true]) },
            { _ in .call(id: 3, "list", [:]) },
        ], environment: environment)

        let refused = try #require(replies[2])
        #expect(refused.isError,
                "the registry is CLOSED: a plausible name is not a reviewed one. \(refused.text)")
        #expect(refused.text.contains(unreviewedDriver),
                "and the caller learns which identifier was not found. \(refused.text)")
        #expect(ListedPage(try #require(replies[3])).rows.isEmpty,
                "nothing was recorded for a session that could never be held")
        #expect(canaryIsAbsent)
    }

    // MARK: A row trying to author the protocol itself

    @Test(arguments: ["delimiter", "completion_regex", "success_string", "frame_template",
                      "result_path", "shell"])
    func `a session row that authors framing is refused before the server serves`(
        key: String
    ) throws {
        // Not tolerated, not ignored, not filed under not-yet-built. Every one
        // of these keys is a way for a file to define what success means, and
        // ADR 005 clause 2 makes a configuration error a reason to refuse
        // SERVICE rather than to serve a quietly different contract.
        let environment = try stage.configured(stage.framingAuthoredInConfiguration(
            "authored", running: try stage.script("authored", echoingSessionWorker),
            key: key, value: "END-OF-TURN"))

        let outcome = try run([.initialize, .initialized,
                               .request(id: 2, method: "tools/list")],
                              environment: environment)

        #expect(outcome.replies[2] == nil, "nothing is served on a file that authors a protocol")
        #expect(outcome.exitStatus == 78,
                "EX_CONFIG, by the same route every other unknown key takes")
    }
}
