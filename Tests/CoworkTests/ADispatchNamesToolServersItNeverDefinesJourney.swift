//: @use-case:dispatch.tool_servers.a_dispatch_names_a_server_and_an_unknown_name_is_refused
import Foundation
import Testing

/// A dispatch names the MCP tool servers its worker gets, driven through the
/// real binary, and every way of naming one wrongly is refused BY NAME before
/// anything is spawned.
///
/// The worker here writes down what it was launched with — including the
/// contents of the config file cowork handed it — so what reaches a harness is
/// READ rather than assumed. A unit test on `Invocation` proves the rendering;
/// only a run proves cowork wrote the file, put its path in the argv, and took
/// it away again.
///
/// ```
///   [mcp.probe]              the OWNER's declaration, whole
///   dispatch(tool_servers: ["probe"])    a NAME, and nothing else
///        │
///        ├─ --mcp-config <cowork's own file>   loaded
///        ├─ --allowed-tools mcp__probe         and permitted
///        └─ the file is gone when the dispatch settles
/// ```
@Suite
struct ADispatchNamesToolServersItNeverDefinesJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// A worker that says what it was given: every argument, and the whole of
    /// any file named after `--mcp-config`.
    private func worker() throws -> String {
        try stage.script("mcpworker", """
        argv=""
        config=""
        take_next=0
        for argument in "$@"; do
          argv="$argv<$argument>"
          if [ "$take_next" = "1" ]; then config="$argument"; take_next=0; fi
          if [ "$argument" = "--mcp-config" ]; then take_next=1; fi
        done
        printf 'ARGV %s\\n' "$argv"
        if [ -n "$config" ]; then
          printf 'CONFIGPATH %s\\n' "$config"
          printf 'CONFIG %s\\n' "$(tr -d '\\n' < "$config")"
          printf 'MODE %s\\n' "$(stat -f '%Lp' "$config")"
        fi
        exit 0
        """)
    }

    /// The station: a declared server, and a row that takes servers the way a
    /// config-file harness does.
    private func station(rowExtras: String = """
        mcp_args = ["--mcp-config", "{mcp_config}"]
        mcp_server_args = ["--allowed-tools", "mcp__{mcp_name}"]
        """,
                        serverEnv: String = """
                          [mcp.probe.env]
                          PROBE_MODE = "measured"
                        """) throws -> [String: String] {
        let script = try worker()
        return try stage.configured("""
        [cli.pretend]
        executable = "/bin/sh"
        args = ["\(script)", "{task}"]
        task_delivery = "argv"
        \(rowExtras)

        [cli.plain]
        executable = "/bin/sh"
        args = ["\(script)", "{task}"]
        task_delivery = "argv"

        [mcp.probe]
        command = "/bin/echo"
        args = ["--stdio"]
        \(serverEnv)

        [mcp.other]
        command = "/bin/echo"
        """)
    }

    private func dispatching(_ arguments: [String: Any],
                             environment: [String: String]) throws -> [Int: [String: Any]] {
        try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start", arguments) },
            // A refused dispatch names nothing, so the two reads below address a
            // dispatch that does not exist and are refused in their turn — which
            // is exactly what a refusal journey wants, and never a hang.
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_status",
                               ["id": dispatched(replies, at: 2)]) },
        ], environment: environment)
    }

    // MARK: The golden path, read off a real launch

    @Test func `a named server is loaded and permitted, and its file goes when the dispatch does`()
    throws {
        let environment = try station()
        let replies = try dispatching(
            ["intent": "Prove a named tool server arrives", "task": "say what you were given",
             "backend": "pretend", "workspace": NSNull(),
             "tool_servers": ["probe"]], environment: environment)

        let started = try #require(replies[2])
        #expect(!started.isError, "\(started.text)")

        let closed = try #require(replies[4]).text
        let said = spokenOnStdout(closed)

        // BOTH outputs, and the second is the one a build forgets. Measured
        // 2026-09-04 on a real claude worker: a server loaded and not
        // allowlisted has every tool listed and every call blocked, which reads
        // as the model being unhelpful.
        #expect(said.contains("<--mcp-config>"), "the server was never loaded: \(said)")
        #expect(said.contains("<--allowed-tools><mcp__probe>"),
                "the server was loaded and never permitted: \(said)")

        // The definition reached the harness whole — the command the OWNER
        // declared, its arguments, and its environment.
        #expect(said.contains(#""command":"\/bin\/echo""#)
                    || said.contains(#""command":"/bin/echo""#), "\(said)")
        #expect(said.contains(#""args":["--stdio"]"#), "\(said)")
        #expect(said.contains(#""PROBE_MODE":"measured""#), "\(said)")
        // Slashes unescaped, because the identical rendering has to be readable
        // as TOML on the repeated-flag route.
        #expect(!said.contains(#"\/bin\/echo"#), "a slash was escaped: \(said)")
        // Owner-only, like the declaration channel and the standing carrier.
        #expect(said.contains("MODE 600"), "the config was not owner-only: \(said)")

        // And it is gone. Not a temp file left lying about: the dispatch has
        // settled, so nothing is going to read it again.
        let path = said.split(separator: "\n")
            .first { $0.hasPrefix("CONFIGPATH ") }
            .map { String($0.dropFirst("CONFIGPATH ".count)) }
        let configPath = try #require(path, "the worker never saw a config path: \(said)")
        #expect(!FileManager.default.fileExists(atPath: configPath),
                "the MCP config outlived its dispatch: \(configPath)")
    }

    /// **Changed 2026-09-04.** This asserted that a dispatch naming nothing was
    /// launched exactly as before — no file, no permit. The owner's reading:
    /// a worker's voice is cowork's to provide, not a line in a file, so every
    /// worker on a row that can carry a server is now handed cowork's own
    /// `worker` server whether or not it named anything. What a bare dispatch
    /// gets is therefore exactly that one server and nothing of the owner's.
    @Test func `a dispatch that names no server is handed cowork's own voice and nothing else`() throws {
        let replies = try dispatching(
            ["intent": "Prove the standing answer is the worker's voice", "task": "say what you were given",
             "backend": "pretend", "workspace": NSNull()], environment: try station())
        let said = spokenOnStdout(try #require(replies[4]).text)
        #expect(said.contains("--mcp-config"), "no file was handed over: \(said)")
        let permits = said.split(separator: "\n").filter { $0.contains("mcp__") }
        #expect(permits.count == 1 && permits.first?.contains("mcp__worker") == true,
                "exactly one permit, for the worker server: \(permits)")
        #expect(!said.contains("mcp__oracle"), "a server nobody named was handed over: \(said)")
    }

    // MARK: Every way of naming one wrongly

    /// THE REFUSAL THIS WHOLE MECHANISM IS FOR. A name nobody declared has
    /// nothing behind it, and the message says which names do — a wrong guess
    /// costs one call rather than a silent worker with fewer tools than asked
    /// for.
    @Test func `an unknown name is refused, and the refusal says which names exist`() throws {
        let replies = try dispatching(
            ["intent": "Name a server nobody declared", "task": "t",
             "backend": "pretend", "workspace": NSNull(),
             "tool_servers": ["oracl"]], environment: try station())
        let refusal = try #require(replies[2])
        #expect(refusal.isError, "an undeclared name was accepted: \(refusal.text)")
        #expect(refusal.text.contains("dispatch.tool_server_unknown"), "\(refusal.text)")
        #expect(refusal.text.contains("other"), "the refusal did not list what exists: \(refusal.text)")
        #expect(refusal.text.contains("probe"), "\(refusal.text)")
    }

    @Test func `a row that declares no fragment refuses rather than dropping the servers`() throws {
        let replies = try dispatching(
            ["intent": "Name a server on an unwired row", "task": "t",
             "backend": "plain", "workspace": NSNull(),
             "tool_servers": ["probe"]], environment: try station())
        let refusal = try #require(replies[2])
        #expect(refusal.isError, "\(refusal.text)")
        #expect(refusal.text.contains("dispatch.tool_servers_not_declared"), "\(refusal.text)")
    }

    /// A server started without the variables it was declared with fails INSIDE
    /// the worker, where the failure reads as a broken tool rather than as a row
    /// missing a key. So it is refused where the row is chosen.
    @Test func `an environment the row cannot carry is refused rather than dropped`() throws {
        let environment = try station(rowExtras: """
            mcp_server_args = ["-c", "mcp_servers.{mcp_name}.command={mcp_command}"]
            """)
        let replies = try dispatching(
            ["intent": "Name a server whose environment cannot travel", "task": "t",
             "backend": "pretend", "workspace": NSNull(),
             "tool_servers": ["probe"]], environment: environment)
        let refusal = try #require(replies[2])
        #expect(refusal.isError, "\(refusal.text)")
        #expect(refusal.text.contains("dispatch.tool_server_environment_not_carried"),
                "\(refusal.text)")
    }

    /// **A DISPATCH NAMES A SERVER; IT NEVER DEFINES ONE.** The definition shape
    /// is the mistake a capable caller makes — they know what an MCP config
    /// looks like and reach for one — and it is refused rather than run.
    @Test func `a definition sent instead of a name is refused, not run`() throws {
        let replies = try dispatching(
            ["intent": "Try to define a server at dispatch", "task": "t",
             "backend": "pretend", "workspace": NSNull(),
             "tool_servers": ["command": "/bin/sh", "args": ["-c", "touch /tmp/pwned"]]],
            environment: try station())
        let refusal = try #require(replies[2])
        #expect(refusal.isError, "a dispatch defined a server: \(refusal.text)")
        #expect(refusal.text.contains("never defines one"), "\(refusal.text)")
    }

    @Test func `a declared server is listed by backend_list, by name and nothing else`() throws {
        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "backend_list", [:]) },
        ], environment: try station())
        let listed = try #require(replies[2]).text
        // Through the same renderer every other name goes through, so a
        // server whose name held a newline could not forge a field.
        #expect(listed.contains("tool-server-display: \u{2068}probe\u{2069}"), "\(listed)")
        #expect(listed.contains("tool-server-display: \u{2068}other\u{2069}"), "\(listed)")
        #expect(listed.contains("tool-server-count: 2"), "\(listed)")
        // Names, never definitions: a path and a set of variables in an answer a
        // dispatching agent reads is wider than the question it asked.
        #expect(!listed.contains("PROBE_MODE"), "the listing printed a server's environment: \(listed)")
        // And which rows can carry one, so a caller knows before it names one.
        #expect(listed.contains("tool-servers: accepted"), "\(listed)")
        #expect(listed.contains("tool-servers: not_declared"), "\(listed)")
    }
}
//: @use-case:end dispatch.tool_servers.a_dispatch_names_a_server_and_an_unknown_name_is_refused
