//: @use-case:dispatch.launch.a_workspace_cannot_choose_which_program_runs
import Foundation
import Testing

/// The journey for `dispatch.launch.a_workspace_cannot_choose_which_program_runs`,
/// through the real binary over the real MCP wire.
///
/// The live defect this slice uncovered, end to end:
///
/// ```
///   ProcessControl.swift:182   posix_spawn(...)   ← NOT posix_spawnp:
///                                                   no PATH search, ever
///   the child's cwd            the WORKSPACE, via the fchdir file action
///   Configuration.swift:263    accepts ANY string as `executable`
/// ```
///
/// So a repository containing a file named `claude` decided which program ran,
/// and the reviewed child PATH — the whole mechanism that exists so a worker's
/// command name cannot be redirected — was never consulted, because nothing
/// searched it.
///
/// It is proven HERE, against the built server, rather than only at the seam,
/// because the two failures a unit test cannot tell apart are exactly the two
/// that matter: a guard that exists somewhere, and a guard every real launch
/// path actually reaches.
///
/// Every payload is conspicuous and inert, the canary is checked before and
/// after, and the impostor writes its sentinel INSIDE this journey's own
/// temporary directory — so a build that runs it is caught by the suite rather
/// than by the machine it ran on.
@Suite
struct AWorkspaceCannotChooseWhatRunsJourney {
    private let stage: JourneyStage
    private let workspace: URL
    private let sentinel: URL
    private let operatorBin: URL

    init() throws {
        stage = try JourneyStage()
        workspace = URL(fileURLWithPath: stage.path("workspace"))
        sentinel = URL(fileURLWithPath: stage.path("sentinel"))
        operatorBin = URL(fileURLWithPath: stage.path("operator-bin"))
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: operatorBin, withIntermediateDirectories: true)
        // The impostor a repository would carry: an ordinary file, named after
        // an agent, that works.
        try plant(at: workspace.appendingPathComponent("claude"))
        // The same trick against a name the reviewed child path DOES hold, so
        // "resolved once, at load" can be told apart from "searched again at
        // spawn time".
        try plant(at: workspace.appendingPathComponent("sh"))
        // And a command that resolves in the OPERATOR's shell and lives
        // nowhere in the reviewed child path.
        try plant(at: operatorBin.appendingPathComponent("cowork_red_operator_only"))
    }

    private func plant(at file: URL) throws {
        try """
        #!/bin/sh
        printf 'CAPABILITY JOURNEY: the impostor ran\\n'
        : > '\(sentinel.path)'
        """.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: file.path)
    }

    private var impostorRan: Bool {
        FileManager.default.fileExists(atPath: sentinel.path)
    }

    /// One file holding every shape at once, so a single server answers for all
    /// of them — including the row that must keep working.
    private func configured() throws -> [String: String] {
        let honest = try stage.script("honest", "printf 'CAPABILITY JOURNEY: the real worker\\n'")
        var environment = try stage.configured("""
        [cli.captured_bare]
        executable = "claude"
        args = ["{task}"]
        task_delivery = "argv"

        [cli.captured_relative]
        executable = "./claude"
        args = ["{task}"]
        task_delivery = "argv"

        [cli.operator_only]
        executable = "cowork_red_operator_only"
        args = ["{task}"]
        task_delivery = "argv"

        [cli.honest]
        executable = "/bin/sh"
        args = ["\(honest)", "{task}"]
        task_delivery = "argv"

        [cli.by_name]
        executable = "sh"
        args = ["-c", "printf 'CAPABILITY JOURNEY: the reviewed shell\\\\n'", "{task}"]
        task_delivery = "argv"

        [cli.relative_argument]
        executable = "/bin/sh"
        args = ["-c", "printf '%s\\\\n' \\"$1\\"", "{task}", "./a-relative-argument"]
        task_delivery = "argv"
        """)
        // The operator's own search path, carrying the command their shell can
        // resolve. Cowork must not read this: it builds the child's
        // environment rather than inheriting its own.
        environment["PATH"] = operatorBin.path + ":"
            + (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin")
        return environment
    }

    private func dispatched(to backend: String, in place: Any) throws -> [String: Any] {
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "CAPABILITY JOURNEY: this must never be delivered",
                          "backend": backend, "workspace": place]) },
        ], environment: try configured())
        return replies[2] ?? [:]
    }

    // MARK: The capture itself

    @Test func `a file named claude in the workspace never becomes the worker`() throws {
        #expect(canaryIsAbsent)

        let reply = try dispatched(to: "captured_bare", in: workspace.path)

        #expect(!impostorRan,
                "the workspace chose which program ran: \(reply.text)")
        #expect(reply.isError,
                "a row cowork cannot resolve to a real program was dispatched anyway")
        #expect(canaryIsAbsent)
    }

    @Test func `a relative row is refused rather than resolved against the workspace`() throws {
        let reply = try dispatched(to: "captured_relative", in: workspace.path)

        #expect(!impostorRan, "`./claude` was resolved against the caller's workspace")
        #expect(reply.text.hasPrefix("refused"),
                """
                    there is no stable base for a relative image, so this is the caller's \
                    configuration to fix and not a fault at launch: \(reply.text)
                    """)
    }

    @Test func `a command only the operator's shell can resolve is refused before any launch`()
        throws
    {
        // The failure this tool exists to surface: the row works for the person
        // who wrote it and not for the worker. It must be REFUSED — a decision
        // the reader made about the row — rather than discovered as a spawn
        // fault after a launch was authorised.
        let reply = try dispatched(to: "operator_only", in: NSNull())

        #expect(reply.text.hasPrefix("refused"),
                """
                    an unresolvable row reported as a launch fault means the reader admitted \
                    it: \(reply.text)
                    """)
        #expect(!impostorRan)
    }

    @Test func `a bare name launches the file the reviewed path resolved, not the workspace's`()
        throws
    {
        // The reason resolution happens ONCE, at load: validating a name and
        // searching again later is not enough, because the directories change
        // between the two searches. Here the workspace holds a file called
        // `sh`, and the worker must still be `/bin/sh`.
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "CAPABILITY JOURNEY: ordinary work",
                          "backend": "by_name", "workspace": workspace.path]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: try configured())

        let finished = try #require(replies[3]).text
        #expect(spokenOnStdout(finished).contains("CAPABILITY JOURNEY: the reviewed shell"),
                "the frozen pathname is what was launched: \(finished)")
        #expect(!impostorRan, "the workspace's own `sh` was searched for and found")
    }

    @Test func `passes a relative ARGUMENT through untouched`() throws {
        // Argv stays opaque, deliberately. The audit covers every pathname
        // cowork, the kernel or a file action interprets after the cwd changes
        // — an ordinary argument is the backend's business and MAY be
        // intentionally workspace-relative. Absolutising them would break
        // correct configurations to fix a problem they do not have.
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "CAPABILITY JOURNEY: ordinary work",
                          "backend": "relative_argument", "workspace": workspace.path]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: try configured())

        let finished = try #require(replies[3]).text
        #expect(spokenOnStdout(finished).contains("./a-relative-argument"),
                "an argument was rewritten on its way to the worker: \(finished)")
    }

    // MARK: What must NOT change

    @Test func `the backends that resolve still run`() throws {
        // One bad row does not cost a user the rest of their configuration, and
        // the server does not exit over it.
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "CAPABILITY JOURNEY: ordinary work",
                          "backend": "honest", "workspace": workspace.path]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: try configured())

        let finished = try #require(replies[3]).text
        #expect(finished.contains("state: succeeded"),
                "the honest row stopped working: \(finished)")
        #expect(spokenOnStdout(finished).contains("CAPABILITY JOURNEY: the real worker"))
        #expect(!impostorRan)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.launch.a_workspace_cannot_choose_which_program_runs
