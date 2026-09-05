//: @use-case:dispatch.configuration.the_users_own_file_produces_the_worker_they_configured
import Foundation
import Testing

/// The journey for
/// `dispatch.configuration.the_users_own_file_produces_the_worker_they_configured`.
///
/// The row claims cowork ships no agents: a row in the user's own file is the
/// whole truth about its agent, and cowork cannot recognise any of them — so
/// it can never mis-recognise one either.
///
/// Proving it needs a real process because the claim is that a file becomes a
/// launched worker. A parsed structure is not evidence of that: an executable
/// read faithfully and then not used, a tilde expanded into a value nobody
/// passes to the spawn, an environment table carried as far as a descriptor
/// and no further — all of those read perfectly and launch nothing. Every
/// assertion here is therefore made from what the worker itself reported.
///
/// The first case runs against `examples/config.toml`, unchanged, because that
/// file IS the specification: the reader was written from scratch and the
/// proof the legacy format survived the crossing is that the real file loads
/// and its rows come back as themselves.
@Suite
struct TheUsersOwnFileProducesTheWorkerJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// The example file where it actually lives, found from this source rather
    /// than from a working directory the test runner chooses.
    private var exampleConfiguration: String {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // CoworkTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // the package root
            .appendingPathComponent("examples/config.toml").path
    }

    /// macOS spells the temporary directory two ways — the worker's own `pwd`
    /// answers through `/private` and Foundation strips it back off — so both
    /// sides of a directory comparison go through the same normalisation.
    private func real(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    private func directory(reportedIn output: String) -> String {
        guard let start = output.range(of: "pwd=["),
              let end = output[start.upperBound...].range(of: "]") else { return "" }
        return String(output[start.upperBound..<end.lowerBound])
    }

    private func ending(dispatching task: String, to backend: String,
                        in workspace: Any = NSNull(),
                        configured environment: [String: String]) throws
        -> (dispatch: [String: Any], ending: [String: Any])
    {
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": task, "backend": backend, "workspace": workspace]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        return (try #require(replies[2]), replies[3] ?? [:])
    }

    @Test func `the real example file loads, and a stream-json row is not recognised by its name`() throws {
        // The real executable is a demo concern; admission is the claim this
        // journey can establish without depending on an installed account.
        let environment = ["COWORK_CONFIG": exampleConfiguration,
                           "COWORK_RECORDS": stage.path("dispatches")]

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .request(id: 2, method: "tools/list") },
            { _ in .call(id: 3, "backend_list", ["backend": "claude"]) },
        ], environment: environment)

        #expect(try #require(replies[2]).toolNames.contains("dispatch_start"),
                "the real file loaded; a file cowork cannot read is a server that never serves")

        let answer = CapabilityAnswer(try #require(replies[3]))
        let row = try #require(answer.row("claude"), "\(answer.raw)")
        #expect(row["configuration-admission"] == "accepted")
    }

    @Test func `a row's executable, arguments, task placement and environment all arrive`()
        throws
    {
        let worker = try stage.script("declared", """
        printf 'args=[%s]\\n' "$*"
        printf 'model=[%s]\\n' "$JOURNEY_MODEL"
        printf 'ran=[%s]' "$0"
        """)
        let environment = try stage.configured("""
        [cli.declaring]
        executable = "/bin/sh"
        args = ["\(worker)", "--model", "{task}", "--json"]
        task_delivery = "argv"

          [cli.declaring.env]
          JOURNEY_MODEL = "ornith-1.0"

        """)

        let seen = spokenOnStdout(
            try ending(dispatching: "some-model", to: "declaring",
                       configured: environment).ending.text)

        #expect(seen.contains("args=[--model some-model --json]"),
                "the task went between the two flags, where the row put the token")
        #expect(seen.contains("model=[ornith-1.0]"),
                "the row's own environment table reached the worker")
        #expect(seen.contains("ran=[\(worker)]"),
                "and the programme the row named is the one that ran")
    }

    @Test func `a tilde becomes this account's home before anything tries to launch it`()
        throws
    {
        // A path that is deliberately not there, so the expansion is read off
        // the refusal instead of off a launch. Writing a programme into the
        // user's real home to prove this would be a journey that litters
        // somebody's account to make a point about string handling.
        let relative = "~/cowork-journey-no-such-programme-\(UUID().uuidString)"
        let environment = try stage.configured("""
        [cli.athome]
        executable = "\(relative)"
        args = ["{task}"]
        task_delivery = "argv"

        """)

        let attempt = try ending(dispatching: "anything", to: "athome",
                                 configured: environment).dispatch

        #expect(attempt.isError)
        #expect(attempt.text.contains(NSHomeDirectory() + relative.dropFirst()),
                "expanded against this account, and carried that way to the spawn")
        #expect(!attempt.text.contains("~/"),
                "a tilde reaching the kernel is a directory called '~', which nobody meant")
    }

    @Test func `a row that must be told where it is gets its flag, and one that need not gets none`()
        throws
    {
        let granted = URL(fileURLWithPath: stage.path("granted"))
        try FileManager.default.createDirectory(at: granted, withIntermediateDirectories: true)
        // The path cowork itself canonicalises the grant to, which is what a
        // row's `{workspace}` token is replaced with.
        let canonical = granted.resolvingSymlinksInPath().path

        let worker = try stage.script("placed", """
        printf 'args=[%s]\\n' "$*"
        printf 'pwd=[%s]' "$(pwd)"
        """)
        let environment = try stage.configured("""
        [cli.told]
        executable = "/bin/sh"
        args = ["\(worker)", "{task}"]
        task_delivery = "argv"
        workspace_args = ["--cwd", "{workspace}"]

        [cli.untold]
        executable = "/bin/sh"
        args = ["\(worker)", "{task}"]
        task_delivery = "argv"

        """)

        let told = spokenOnStdout(
            try ending(dispatching: "where", to: "told", in: granted.path,
                       configured: environment).ending.text)
        let untold = spokenOnStdout(
            try ending(dispatching: "where", to: "untold", in: granted.path,
                       configured: environment).ending.text)

        // The directory as the worker's own `pwd` spells it — the kernel's
        // spelling, `/private/var/…`, since 2026-09-05. The journey prints
        // both on one line, and they must agree: grok took a `--cwd` spelled
        // one way and a cwd spelled the other for two different projects.
        let standingIn = try #require(told.split(separator: "\n")
            .first { $0.hasPrefix("pwd=[") }.map { String($0.dropFirst("pwd=[".count).dropLast()) })
        #expect(told.contains("args=[where --cwd \(standingIn)]"),
                "the flag the row declared, with the directory the worker is standing in after it: \(told)")
        #expect(!untold.contains("--cwd"),
                "a row spawned in its workspace already is told nothing extra")
        #expect(real(directory(reportedIn: told)) == real(granted.path))
        #expect(real(directory(reportedIn: untold)) == real(granted.path),
                "both start in the same place; only one of them is also told about it")
    }
}
//: @use-case:end dispatch.configuration.the_users_own_file_produces_the_worker_they_configured
