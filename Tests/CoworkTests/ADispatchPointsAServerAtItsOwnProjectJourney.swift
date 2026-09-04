//: @use-case:dispatch.tool_servers.a_dispatch_points_a_declared_server_at_its_own_project#journey
import Foundation
import Testing

/// One `[mcp.probe]`, many projects — driven through the real binary, with the
/// config file the worker was actually handed read back off its own stdout.
///
/// ```
///   [mcp.probe.env]                       the owner's declaration
///   PROBE_ROOT = "/repos/cowork"
///   PROBE_MODE = "measured"
///
///   tool_servers: [{"name": "probe",      this dispatch's project
///                   "env": {"PROBE_ROOT":  "/…/scratch",
///                           "PROBE_AGENT": "lane-inline"}}]
///        │
///        └─ the file says PROBE_ROOT the caller's, PROBE_MODE the owner's,
///           PROBE_AGENT the caller's — and the NEXT bare dispatch says
///           PROBE_ROOT the owner's again
/// ```
@Suite
struct ADispatchPointsAServerAtItsOwnProjectJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// The same worker the sibling journey uses: it prints its argv and the
    /// whole of the file named after `--mcp-config`.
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
          printf 'CONFIG %s\\n' "$(tr -d '\\n' < "$config")"
        fi
        exit 0
        """)
    }

    private func station() throws -> [String: String] {
        let script = try worker()
        return try stage.configured("""
        [cli.pretend]
        executable = "/bin/sh"
        args = ["\(script)", "{task}"]
        task_delivery = "argv"
        mcp_args = ["--mcp-config", "{mcp_config}"]
        mcp_server_args = ["--allowed-tools", "mcp__{mcp_name}"]

        [mcp.probe]
        command = "/bin/echo"
        args = ["--stdio"]

          [mcp.probe.env]
          PROBE_ROOT = "/repos/cowork"
          PROBE_MODE = "measured"
        """)
    }

    private func dispatching(_ servers: Any, environment: [String: String],
                             intent: String) throws -> [Int: [String: Any]] {
        try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": intent, "task": "say what you were given",
                          "backend": "pretend", "workspace": NSNull(),
                          "tool_servers": servers]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_status",
                               ["id": dispatched(replies, at: 2)]) },
        ], environment: environment)
    }

    // MARK: The merge, read off the file the worker was handed

    @Test func `an inline env overrides one key, leaves the declaration's others, and adds its own`()
    throws {
        let replies = try dispatching(
            [["name": "probe",
              "env": ["PROBE_ROOT": "/repos/other-project", "PROBE_AGENT": "lane-inline"]]],
            environment: try station(),
            intent: "Point the declared server at this project")

        let started = try #require(replies[2])
        #expect(!started.isError, "\(started.text)")
        let said = spokenOnStdout(try #require(replies[4]).text)

        // The caller's, over the owner's.
        #expect(said.contains(#""PROBE_ROOT":"/repos/other-project""#), "\(said)")
        // The owner's own, untouched.
        #expect(said.contains(#""PROBE_MODE":"measured""#), "\(said)")
        // The caller's own, added — a variable the declaration never mentions.
        #expect(said.contains(#""PROBE_AGENT":"lane-inline""#), "\(said)")
        // Still the OWNER's command. The object carried none and could not.
        #expect(said.contains(#""command":"/bin/echo""#), "\(said)")
        #expect(said.contains("<--allowed-tools><mcp__probe>"), "\(said)")
    }

    /// The declaration is not edited, and an override is not sticky. The next
    /// dispatch that names the server bare gets the owner's own file.
    @Test func `a bare name after an override still gets the owner's own values`() throws {
        let environment = try station()
        _ = try dispatching([["name": "probe", "env": ["PROBE_ROOT": "/repos/other-project"]]],
                            environment: environment, intent: "Point it elsewhere first")
        let replies = try dispatching(["probe"], environment: environment,
                                      intent: "And then name it bare")
        let said = spokenOnStdout(try #require(replies[4]).text)
        #expect(said.contains(#""PROBE_ROOT":"/repos/cowork""#),
                "an override outlived its dispatch: \(said)")
        #expect(!said.contains("other-project"), "\(said)")
    }

    // MARK: What a resume inherits

    /// A resume takes no `tool_servers` of its own — it inherits — so the
    /// project a predecessor was pointed at has to survive the boundary. It is
    /// re-resolved rather than replayed: the record stores the caller's
    /// overrides, and what the NAME means is whatever the owner's file says now.
    ///
    /// The successor's own record carries the overrides too, or a third
    /// generation would be the one that quietly lost them.
    @Test func `a resumed dispatch is still pointed at its predecessor's project`() throws {
        let script = try stage.script("resumable", """
        argv=""
        config=""
        take_next=0
        for argument in "$@"; do
          argv="$argv<$argument>"
          if [ "$take_next" = "1" ]; then config="$argument"; take_next=0; fi
          if [ "$argument" = "--mcp-config" ]; then take_next=1; fi
        done
        printf 'ARGV %s\\n' "$argv"
        if [ -n "$config" ]; then printf 'CONFIG %s\\n' "$(tr -d '\\n' < "$config")"; fi
        printf '{"session_id":"N-POINTED-ONWARD"}\\n'
        exit 0
        """)
        let environment = try stage.configured("""
        [cli.pretend]
        executable = "/bin/sh"
        args = ["\(script)", "{task}"]
        task_delivery = "argv"
        continuation_field = "session_id"
        resume_args = ["--resume", "{resume}"]
        mcp_args = ["--mcp-config", "{mcp_config}"]
        mcp_server_args = ["--allowed-tools", "mcp__{mcp_name}"]

        [mcp.probe]
        command = "/bin/echo"

          [mcp.probe.env]
          PROBE_ROOT = "/repos/cowork"
          PROBE_MODE = "measured"
        """)

        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "Point it, then continue", "task": "first leg",
                          "backend": "pretend", "workspace": NSNull(),
                          "tool_servers": [["name": "probe",
                                            "env": ["PROBE_ROOT": "/repos/other-project"]]]]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_resume",
                               ["id": dispatched(replies, at: 2), "task": "second leg",
                                "intent": "Continue the pointed work"]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": dispatched(replies, at: 4), "timeout_seconds": 20]) },
            { replies in .call(id: 6, "dispatch_status",
                               ["id": dispatched(replies, at: 4)]) },
            // A THIRD leg, off the successor. It is the only thing that proves
            // the successor's OWN record kept the overrides rather than merely
            // being handed them once.
            { replies in .call(id: 7, "dispatch_resume",
                               ["id": dispatched(replies, at: 4), "task": "third leg",
                                "intent": "Continue once more"]) },
            { replies in .call(id: 8, "dispatch_wait",
                               ["id": dispatched(replies, at: 7), "timeout_seconds": 20]) },
            { replies in .call(id: 9, "dispatch_status",
                               ["id": dispatched(replies, at: 7)]) },
        ], environment: environment)

        let resumed = try #require(replies[4])
        #expect(!resumed.isError, "\(resumed.text)")
        let said = spokenOnStdout(try #require(replies[6]).text)
        #expect(said.contains("<--resume>"), "this was not a resume: \(said)")
        // The predecessor's project, on the second leg.
        #expect(said.contains(#""PROBE_ROOT":"/repos/other-project""#),
                "the resume lost the project it was pointed at: \(said)")
        // And the owner's own key still beside it, re-read from today's file.
        #expect(said.contains(#""PROBE_MODE":"measured""#), "\(said)")

        let third = spokenOnStdout(try #require(replies[9]).text)
        #expect(third.contains(#""PROBE_ROOT":"/repos/other-project""#),
                "the successor's record did not keep the override: \(third)")
    }

    // MARK: The rule that does not move

    /// **A command in an object is refused BY NAME, not ignored.** A caller who
    /// believed they had chosen the program and was quietly given the owner's
    /// is a caller who has not been told what ran.
    @Test func `a command inside an object entry is refused by name`() throws {
        let replies = try dispatching(
            [["name": "probe", "command": "/bin/sh", "args": ["-c", "touch /tmp/pwned"]]],
            environment: try station(), intent: "Try to define a server inline")
        let refusal = try #require(replies[2])
        #expect(refusal.isError, "a dispatch defined a server: \(refusal.text)")
        #expect(refusal.text.contains("`command`"), "\(refusal.text)")
        #expect(refusal.text.contains("rather than defining one"), "\(refusal.text)")
    }

    @Test(arguments: [
        ("DYLD_INSERT_LIBRARIES", "dispatch.tool_server_environment_protected"),
        ("PATH", "dispatch.tool_server_environment_protected"),
        ("PROBE_API_KEY", "dispatch.tool_server_environment_carries_a_secret"),
    ])
    func anInlineEnvironmentMeetsTheSameLocksTheFileDoes(_ key: String, _ code: String) throws {
        let replies = try dispatching(
            [["name": "probe", "env": [key: "anything"]]],
            environment: try station(), intent: "Try a key the file itself refuses")
        let refusal = try #require(replies[2])
        #expect(refusal.isError, "\(key) was carried: \(refusal.text)")
        #expect(refusal.text.contains(code), "\(refusal.text)")
    }

    @Test func `an object with no name is refused, and says what an entry is`() throws {
        let replies = try dispatching([["env": ["PROBE_ROOT": "/anywhere"]]],
                                      environment: try station(), intent: "Send an entry with no name")
        let refusal = try #require(replies[2])
        #expect(refusal.isError, "\(refusal.text)")
        #expect(refusal.text.contains("no `name`"), "\(refusal.text)")
    }

    @Test func `an unknown name in an object is refused exactly as a bare one is`() throws {
        let replies = try dispatching([["name": "prob", "env": ["PROBE_ROOT": "/anywhere"]]],
                                      environment: try station(), intent: "Misspell the name")
        let refusal = try #require(replies[2])
        #expect(refusal.isError, "\(refusal.text)")
        #expect(refusal.text.contains("dispatch.tool_server_unknown"), "\(refusal.text)")
        #expect(refusal.text.contains("probe"), "\(refusal.text)")
    }

    @Test func `a key an entry does not carry is refused by name`() throws {
        let replies = try dispatching([["name": "probe", "environment": ["A": "b"]]],
                                      environment: try station(), intent: "Misspell the key")
        let refusal = try #require(replies[2])
        #expect(refusal.isError, "\(refusal.text)")
        #expect(refusal.text.contains("`environment`"), "\(refusal.text)")
    }

    /// The tool's own words, because this argument is read by an agent deciding
    /// what its worker can do and the owner cares that it reads as English.
    @Test func `the tool description says the object form exists and what it may carry`() throws {
        let replies = try ask([.initialize, .initialized,
                               .request(id: 2, method: "tools/list")],
                              environment: try station())
        let text = "\(try #require(replies[2]))"
        #expect(text.contains("ORACLE_ROOT_DIR"), "the object form is not shown")
        #expect(text.contains("merged OVER the declaration"), "the merge rule is not stated")
        #expect(text.contains("REFUSED BY NAME"), "the refusal is not stated")
    }

    /// `backend_list` is where a caller finds out which servers exist, so it is
    /// where they should also learn that an entry may point one at their work.
    @Test func `backend_list's own words say the object form exists`() throws {
        let replies = try ask([.initialize, .initialized,
                               .request(id: 2, method: "tools/list")],
                              environment: try station())
        let text = "\(try #require(replies[2]))"
        #expect(text.contains("still nothing a dispatch can define"),
                "backend_list does not mention the object form")
    }

    /// A blank name is one mistake and gets one message, whichever way the
    /// entry was spelled.
    @Test func `a blank name gets the same message as a bare string or as an object`() throws {
        let environment = try station()
        for servers in [["  "] as Any, [["name": "  "]] as Any] {
            let refusal = try #require(
                try dispatching(servers, environment: environment,
                                intent: "Send a blank name")[2])
            #expect(refusal.isError, "\(refusal.text)")
            #expect(refusal.text.contains("blank tool server name"), "\(refusal.text)")
        }
    }
}
//: @use-case:end dispatch.tool_servers.a_dispatch_points_a_declared_server_at_its_own_project#journey
