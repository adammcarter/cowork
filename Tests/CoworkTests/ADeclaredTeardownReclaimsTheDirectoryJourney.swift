import Foundation
import Testing

/// The journey for
/// `dispatch.workspace.the_callers_teardown_command_runs_as_argv_and_its_failure_is_recorded`
/// — and the composition-root wiring pin (risk R10): everything the unit
/// suites prove about teardown is worthless if the built binary never wires
/// the runner, so the golden path here drives the real server end to end:
/// the served `teardown` argument, the birth-frozen record, the settle, the
/// hook, the reclaim, and the rendered fact.
///
/// The interactive test is risk R5's pin at the same fidelity: a completed
/// TURN is not a settle, and the directory survives `awaiting_input` however
/// eagerly the dispatch declared its teardown.
@Suite
struct ADeclaredTeardownReclaimsTheDirectoryJourney {
    private let stage: JourneyStage
    private let records: URL
    private let workspaces: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
        workspaces = records.appendingPathComponent("workspaces", isDirectory: true)
    }

    /// A caller's hook: a staged executable bash script, run as the teardown
    /// argv's own image — no `/bin/sh -c`, no wrapper row, exactly the file
    /// the declaration names. Bash, never sh.
    private func hook(_ name: String, body: String) throws -> String {
        let file = URL(fileURLWithPath: stage.path("\(name).sh"))
        try "#!/bin/bash\n\(body)\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: file.path)
        return file.path
    }

    private func directories(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isDirectoryKey]
        ).filter {
            try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        }.map(\.lastPathComponent).sorted()
    }

    /// A snapshot taken from inside a conversation step, carried out to the
    /// assertion.
    private final class Box<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var held: Value?
        var value: Value? {
            get { lock.withLock { held } }
            set { lock.withLock { held = newValue } }
        }
    }

//: @use-case:dispatch.workspace.the_callers_teardown_command_runs_as_argv_and_its_failure_is_recorded
    @Test func `a succeeded dispatch's declared teardown runs and the directory is gone`()
        throws {
        #expect(canaryIsAbsent)
        let marker = stage.path("order-marker")
        let probe = try hook("probe", body: """
            if [ -d "$1" ]; then echo dir-present > \(marker); else echo dir-absent > \(marker); fi
            """)
        let environment = try stage.configured("""
        [cli.worker]
        executable = "/bin/pwd"
        args = []
        task_delivery = "stdin_raw"
        verdict = "exit_code"

        """)

        // `drain` is the synchronisation: cowork's departure awaits its
        // tracked teardowns after the worker drain, so once the process has
        // exited, every fact is written and every reclaim has run.
        let outcome = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "report the location", "backend": "worker",
                          "workspace": "provisioned",
                          "teardown": ["command": [probe, "{workspace}"]]]) },
            { replies in .call(id: 3, "wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
        ], environment: environment)

        #expect(outcome.exitStatus == 0, "cowork serves, drains its teardown, and exits cleanly")
        let accepted = try #require(outcome.replies[2])
        #expect(!accepted.isError,
                "the declared teardown is a served argument, not a stray key: \(accepted.text)")
        let id = identifier(accepted)
        let ended = try #require(outcome.replies[3]).text
        #expect(fact("state", in: ended) == "succeeded", "\(ended)")

        let spoken = try? String(contentsOfFile: marker, encoding: .utf8)
        #expect(spoken?.trimmingCharacters(in: .whitespacesAndNewlines) == "dir-present", """
            the caller's hook ran FIRST, while its directory still existed — \
            marker: \(spoken ?? "never written")
            """)
        #expect(try directories(in: workspaces) == ["quarantine", "reclaiming"],
                "the provisioned directory is gone from cowork's root")
        #expect(!FileManager.default.fileExists(
                    atPath: workspaces.appendingPathComponent(id).path))

        // A SECOND process reads the fact off the durable record — which is
        // the whole point of writing it down.
        let read = try ask([.initialize, .initialized, .call(id: 2, "status", ["id": id])],
                           environment: environment)
        let status = try #require(read[2]).text
        #expect(status.contains("teardown-hook-exit: 0"), "\(status)")
        #expect(status.contains("teardown-reclaim: removed"), "\(status)")
        #expect(fact("state", in: status) == "succeeded",
                "teardown never rewrites the outcome. \(status)")
        #expect(canaryIsAbsent)
    }
//: @use-case:end dispatch.workspace.the_callers_teardown_command_runs_as_argv_and_its_failure_is_recorded

//: @use-case:dispatch.workspace.teardown_uses_the_recorded_terminal_state_policy
    @Test func `a widened cancelled tears down during the drain and cowork waits for it`()
        throws {
        // The recorded policy, read where it is hardest to honour: the client
        // leaves while the worker is still running, so cowork claims
        // `cancelled` on its way out — and `cancelled` is in THIS dispatch's
        // recorded set, so the teardown is spawned BY the drain itself.
        //
        // The drain re-reads its tracked teardowns each turn for exactly this
        // reason. A snapshot taken before the workers were stopped would hold
        // nothing, cowork would exit while a hook was mid-run, and the fact —
        // possibly a half-run reclaim with it — would go with the process.
        // Every other test populates the teardowns before shutdown, so that
        // regression would stay green everywhere else.
        #expect(canaryIsAbsent)
        let marker = stage.path("drain-marker")
        let slow = try hook("slow-drain", body: """
            sleep 0.5
            echo "$1" > \(marker)
            """)
        let environment = try stage.configured(stage.backend(
            "lingerer", running: try stage.script("lingerer", "sleep 30")))

        let outcome = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "keep going", "backend": "lingerer",
                          "workspace": "provisioned",
                          "teardown": ["command": [slow, "{workspace}"],
                                       "on": ["succeeded", "cancelled"]]]) },
        ], environment: environment)

        #expect(outcome.exitStatus == 0)
        let id = identifier(try #require(outcome.replies[2]))
        let spoken = (try? String(contentsOfFile: marker, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(spoken?.hasSuffix(id) == true, """
            the hook ran to completion before cowork left, on the directory it was \
            handed — marker: \(spoken ?? "never written")
            """)
        #expect(!FileManager.default.fileExists(
                    atPath: workspaces.appendingPathComponent(id).path),
                "and the reclaim behind it ran too, rather than going with the process")

        let read = try ask([.initialize, .initialized, .call(id: 2, "status", ["id": id])],
                           environment: environment)
        let status = try #require(read[2]).text
        #expect(fact("state", in: status) == "cancelled", "\(status)")
        #expect(status.contains("teardown-reclaim: removed"), """
            the fact is durable before cowork exits, so a later reader is told what \
            happened rather than finding a directory gone and no account of it: \(status)
            """)
        #expect(canaryIsAbsent)
    }
//: @use-case:end dispatch.workspace.teardown_uses_the_recorded_terminal_state_policy

//: @use-case:dispatch.workspace.unresolved_evidence_holds_the_directory
    @Test func `a completed turn keeps the directory and only the committed settle releases it`()
        throws {
        // Risk R5. An interactive dispatch between turns is `awaiting_input`
        // — a LIVE worker whose settlement is still pending — and however
        // eagerly its teardown was declared, a turn is not a settle. Only
        // `finish`, which commits the ending and settles its evidence, may
        // release the directory.
        #expect(canaryIsAbsent)
        let environment = try stage.configured(stage.interactiveBackend(
            "chatty", running: try stage.script("chatty", echoingSessionWorker)))

        let presentBetweenTurns = Box<Bool>()
        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": sessionPayload("turn one"), "backend": "chatty",
                          "workspace": "provisioned", "interactive": true,
                          "teardown": ["command": ["/usr/bin/true", "{workspace}"]]]) },
            { replies in .call(id: 3, "wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { [workspaces] replies in
                // Between turns, from inside the live session: the worker is
                // awaiting input, and its directory must still be there.
                let directory = workspaces
                    .appendingPathComponent(dispatched(replies, at: 2), isDirectory: true)
                presentBetweenTurns.value =
                    FileManager.default.fileExists(atPath: directory.path)
                return .call(id: 4, "finish",
                             ["id": dispatched(replies, at: 2), "expected_turn_id": 1])
            },
            { replies in .call(id: 5, "wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
        ], environment: environment)

        let awaiting = try #require(replies[3]).text
        #expect(fact("state", in: awaiting) == "awaiting_input", "\(awaiting)")
        #expect(presentBetweenTurns.value == true, """
            a completed TURN triggers no teardown: the record is live, its settlement \
            pending, and the directory is the worker's for the whole conversation
            """)

        let id = dispatched(replies, at: 2)
        let closed = try #require(replies[5]).text
        #expect(fact("state", in: closed) == "succeeded", "\(closed)")
        #expect(!FileManager.default.fileExists(
                    atPath: workspaces.appendingPathComponent(id).path),
                "the committed settle behind `finish` is what releases the directory")
        #expect(try directories(in: workspaces) == ["quarantine", "reclaiming"])
        #expect(canaryIsAbsent)
    }
//: @use-case:end dispatch.workspace.unresolved_evidence_holds_the_directory

    @Test func `a teardown object without its command is refused naming the missing half`()
        throws {
        // The one-object shape makes a standalone endings list unrepresentable
        // as two keys; what remains representable is an object missing its
        // `command`, and the transport refuses it naming that field — the way
        // a malformed `acknowledge_changed_backend` is refused — before the
        // dispatcher, the workspace, or anything else is touched.
        let environment = try stage.configured("""
        [cli.worker]
        executable = "/bin/pwd"
        args = []
        task_delivery = "stdin_raw"

        """)
        let replies = try ask([
            .initialize, .initialized,
            .call(id: 2, "dispatch",
                  ["task": "work", "backend": "worker", "workspace": "provisioned",
                   "teardown": ["on": ["succeeded", "failed"]]]),
        ], environment: environment)

        let refused = try #require(replies[2])
        #expect(refused.isError)
        #expect(refused.text.hasPrefix("refused: "), "\(refused.text)")
        #expect(refused.text.contains("command"),
                "the refusal names the missing half of the object: \(refused.text)")
        #expect(try directories(in: workspaces).isEmpty
                    || directories(in: workspaces) == ["quarantine", "reclaiming"],
                "the refusal happens before anything is provisioned")
        #expect(canaryIsAbsent)
    }

    @Test func `follow_up refuses the teardown key as one it does not declare`() throws {
        // GUARD — green now and it must stay green: a follow-up inherits its
        // predecessor's workspace and cannot acquire a teardown of its own.
        // The declared-keys gate is what keeps that structural, exactly as it
        // was for the deleted `provision` key.
        let environment = try stage.configured("""
        [cli.worker]
        executable = "/bin/pwd"
        args = []
        task_delivery = "stdin_raw"

        """)
        let replies = try ask([
            .initialize, .initialized,
            .call(id: 2, "follow_up",
                  ["id": "d_nobody", "task": "more",
                   "teardown": ["command": ["/usr/bin/true"]]]),
        ], environment: environment)

        let refused = try #require(replies[2])
        #expect(refused.isError)
        #expect(refused.text.contains("`teardown` is not an argument it declares"),
                "the stray key stops at the declared-keys gate: \(refused.text)")
        #expect(canaryIsAbsent)
    }
}
