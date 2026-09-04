//: @use-case:session.interactive_is_refused_unless_a_reviewed_driver_owns_it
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

    /// A worker whose first act is to leave a mark, and the mark's path.
    ///
    /// `list` coming back empty proves NO RECORD was written. It does not prove
    /// no worker was started — a build that spawned the backend, watched the
    /// session handshake fail and then refused would pass `rows.isEmpty` having
    /// already run the user's agent. That is a side effect, and obligation 7
    /// says the refusal comes before any of them.
    private func aBackendThatWouldLeaveAMark(_ name: String, sentinel: String) throws -> String {
        stage.oneShotBackend(
            name, running: try stage.script(name, sentinelPlantingWorker(sentinel)))
    }

    @Test func `interactive dispatch to a one-shot backend is refused before anything runs`()
        throws {
        #expect(canaryIsAbsent)
        let sentinel = stage.path("quiet-started")
        let environment = try stage.configured(
            try aBackendThatWouldLeaveAMark("quiet", sentinel: sentinel))

        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("a conversation this row cannot hold"),
                          "backend": "quiet", "workspace": NSNull(), "interactive": true]) },
            { _ in .call(id: 3, "dispatch_list", ["scope": "global"]) },
        ], environment: environment)

        let refused = try #require(replies[2])
        #expect(refused.isError,
                "ADR 016 clause 4 refuses an unsupported operation by name. \(refused.text)")
        #expect(refused.text.hasPrefix("refused: "), "\(refused.text)")
        #expect(refused.text.contains("interactive"),
                "and it says which operation this row cannot do. \(refused.text)")
        #expect(ListedPage(try #require(replies[3])).rows.isEmpty,
                "no record was created")
        #expect(!FileManager.default.fileExists(atPath: sentinel), """
        and no worker was started either. A refusal that spawns first and decides \
        second is not a refusal before side effects.
        """)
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
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("an ordinary one-shot task"),
                          "backend": "quiet", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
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
        let sentinel = stage.path("pretender-started")
        let environment = try stage.configured(stage.interactiveBackend(
            "pretender", running: try stage.script("pretender", sentinelPlantingWorker(sentinel)),
            driver: unreviewedDriver))

        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("a driver nobody reviewed"),
                          "backend": "pretender", "workspace": NSNull(),
                          "interactive": true]) },
            { _ in .call(id: 3, "dispatch_list", ["scope": "global"]) },
        ], environment: environment)

        let refused = try #require(replies[2])
        #expect(refused.isError,
                "the registry is CLOSED: a plausible name is not a reviewed one. \(refused.text)")
        #expect(refused.text.contains(unreviewedDriver),
                "and the caller learns which identifier was not found. \(refused.text)")
        #expect(ListedPage(try #require(replies[3])).rows.isEmpty,
                "nothing was recorded for a session that could never be held")
        #expect(!FileManager.default.fileExists(atPath: sentinel), """
        and nothing was STARTED for it either: an identifier outside the closed \
        registry is answerable without running anything.
        """)
        #expect(canaryIsAbsent)
    }

    // MARK: What the interactive child is born holding

    @Test func `an interactive child is born with exactly one variable more`() throws {
        // DRIVER — the real binary's interactive spawn. The derived root is a
        // named baseline field; the turn channel remains the one extra field.
        // The SIBLING of `TheChildIsBornCleanJourney`'s exact-set test, and that
        // test is not to be moved. Its comment says why the set is named one by
        // one rather than checked for absences: *"nothing leaked" is satisfied
        // by a build that quietly ADDS something nobody reviewed.*
        //
        // A session needs a turn channel, and it cannot reuse the declaration
        // channel — that is one `declaration.json` per dispatch, and a session
        // declares a result per TURN. So the variable is added, and the shipped
        // exact set stays exactly true for one-shot workers by the variable
        // appearing ONLY when the dispatch is interactive. A conditional,
        // declared, tested addition is not the quiet one that test catches.
        //
        // `env` itself with no shell between it and the spawn, for the reason
        // the shipped test gives: a shell adds `PWD`, `SHLVL` and `_` of its
        // own, and a journey that read those would be measuring bash.
        let environment = try stage.configured("""
        [cli.exposed]
        executable = "/usr/bin/env"
        args = []
        task_delivery = "stdin_raw"

        [cli.exposed.session]
        driver = "\(sessionDriver)"

        """)
        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("say what you were given"),
                          "backend": "exposed", "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_status", ["id": dispatched(replies, at: 2)]) },
        ], environment: environment)

        let said = spokenOnStdout(try #require(replies[4]).text)
        let keys = Set(said.split(separator: "\n").compactMap {
            $0.split(separator: "=", maxSplits: 1).first.map(String.init)
        })
        // `COWORK_MESSAGE_PATH` joined the shipped set on 2026-09-04: it is
        // where a worker speaks WITHOUT stopping, it is handed to every worker
        // rather than only an interactive one, and it is sealed with the
        // declaration's own token. Named here rather than counted, for the
        // reason this assertion exists at all.
        // `COWORK_ASK_PATH` and `COWORK_ANSWER_PATH` joined it the same day and
        // under the same review: they are the two halves of `ask_parent`, where
        // a worker puts a question it is STOPPED on and where it watches for the
        // answer. Both are file paths inside the same per-dispatch directory
        // under the same secret, so what a worker can reach is unchanged and
        // only what it can SAY has widened.
        #expect(keys == ["PATH", "HOME", "USER", "LANG",
                         "COWORK_DISPATCH_ID", "COWORK_ROOT_ID",
                         "COWORK_DECLARE_PATH", "COWORK_DECLARE_TOKEN",
                         "COWORK_MESSAGE_PATH",
                         "COWORK_ASK_PATH", "COWORK_ANSWER_PATH",
                         "COWORK_TURN_PATH"], """
        the shipped set for a row that declares no env of its own, plus the turn \
        channel, and nothing else: \(said)
        """)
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
//: @use-case:end session.interactive_is_refused_unless_a_reviewed_driver_owns_it
