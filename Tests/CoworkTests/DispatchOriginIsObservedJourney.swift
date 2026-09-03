import Foundation
import Testing

/// Dispatch origin through the shipped binary.
///
/// There are four caller-reachable roads that create a durable dispatch:
/// `dispatch`, `resume`, a configured role tool, and `hands`. Their real MCP
/// schemas and handlers are both closed over `origin`; callers can request work
/// but cannot assert who requested it. The driver then launches the built
/// cowork executable, snapshots that live process through the kernel, runs a
/// real worker whose parent is the same process, and compares the independently
/// observed pid/start pair with the origin in `record.json`. Known launch cwd
/// and `TMUX_PANE` prove those two ordinary composition-root wires. Launcher
/// facts remain covered by the deterministic ancestor-walk suite: this journey
/// does not claim a tty fact its independent snapshot did not establish.
///
/// Swift cannot make a future `origin:` overload fail this suite at compile
/// time. Review must therefore also inspect `Sources/CoworkKit/Dispatcher.swift`
/// for the public `dispatch`/`followUp` signatures and `Sources/Cowork/main.swift`
/// for the dispatch/resume/role/hands vocabularies and forwarding. The two
/// executable guards below pin every caller surface those files expose today.
@Suite
struct DispatchOriginIsObservedJourney {
    private static let role = """
    name = "origin_guard"
    description = "Dispatch a brief without caller attribution."

    [[slot]]
    name = "brief"
    description = "The work to pass through."
    ---
    Carry out this brief exactly:
    {brief}
    """

    private func callerSurfaceStage() throws -> (stage: JourneyStage,
                                                  environment: [String: String]) {
        let stage = try JourneyStage()
        let roles = URL(fileURLWithPath: stage.path("roles"))
        try FileManager.default.createDirectory(at: roles, withIntermediateDirectories: true)
        try Self.role.write(to: roles.appendingPathComponent("origin-guard.role"),
                            atomically: true, encoding: .utf8)
        let worker = try stage.script("caller-surface-worker", "exit 0")
        return (stage, try stage.configured(stage.backend("worker", running: worker)))
    }

    @Test func `every dispatch creating tool schema excludes caller supplied origin`() throws {
        let fixture = try callerSurfaceStage()
        let listed = try #require(try ask([
            .initialize,
            .initialized,
            .request(id: 2, method: "tools/list"),
        ], environment: fixture.environment)[2])

        for toolName in ["dispatch_start", "dispatch_resume", "role_origin_guard",
                         "backend_prove"] {
            let tool = try #require(listed.tool(toolName), "\(toolName) was not served")
            let schema = try #require(tool["inputSchema"] as? [String: Any])
            let properties = try #require(schema["properties"] as? [String: Any])
            #expect(properties["origin"] == nil,
                    "\(toolName) advertises caller-supplied dispatch attribution")
            #expect(schema["additionalProperties"] as? Bool == false,
                    "\(toolName) does not advertise a closed caller vocabulary")
        }
    }

    @Test func `every dispatch creating tool rejects caller supplied origin by name`() throws {
        let fixture = try callerSurfaceStage()
        let forged: [String: Any] = [
            "processID": 1,
            "startedAt": ["seconds": 1, "microseconds": 1],
        ]
        let calls: [(id: Int, tool: String, arguments: [String: Any])] = [
            (2, "dispatch_start", [
                "intent": "Forge ordinary attribution",
                "task": "must be refused",
                "backend": "worker",
                "workspace": NSNull(),
                "origin": forged,
            ]),
            (3, "dispatch_resume", [
                "id": "d_nobody",
                "intent": "Forge resumed attribution",
                "task": "must be refused",
                "origin": forged,
            ]),
            (4, "role_origin_guard", [
                "intent": "Forge role attribution",
                "brief": "must be refused",
                "backend": "worker",
                "workspace": NSNull(),
                "origin": forged,
            ]),
            (5, "backend_prove", [
                "backend": "worker",
                "origin": forged,
            ]),
        ]
        let replies = try ask(
            [.initialize, .initialized] + calls.map {
                .call(id: $0.id, $0.tool, $0.arguments)
            },
            environment: fixture.environment)

        for call in calls {
            let reply = try #require(replies[call.id], "\(call.tool) did not answer")
            #expect(reply.isError,
                    "\(call.tool) accepted caller-supplied dispatch attribution: \(reply.text)")
            #expect(reply.text.contains("`origin` is not an argument it declares"),
                    "\(call.tool) did not reject origin by name: \(reply.text)")
        }
    }

//: @use-case:dispatch.observe.accepting_agent_session_is_durable_and_exact
    @Test func `a real worker dispatch records the live cowork process as its origin`() throws {
        let stage = try JourneyStage()
        let worker = try stage.script("origin-worker", """
        printf 'worker-parent=%s\n' "$PPID"
        """)
        var environment = try stage.configured(stage.backend("worker", running: worker))
        environment["TMUX_PANE"] = "%origin-journey"
        environment["SIDECAR_AGENT_CLIENT"] = " Codex "
        environment["SIDECAR_AGENT_SESSION_ID"] = " Live-Agent "

        let outcome = try conversing(in: stage.root.path, [
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start", [
                "intent": "Record real dispatch origin",
                "task": "report the accepting cowork",
                "backend": "worker",
                "workspace": NSNull(),
            ]) },
            { replies in .call(id: 3, "dispatch_wait", [
                "id": identifier(replies[2]),
                "timeout_seconds": 120,
            ]) },
        ], environment: environment)
        let observed = try #require(
            outcome.serverProcess,
            "the harness could not read the live cowork process from the kernel")
        let id = identifier(outcome.replies[2])
        let status = try #require(outcome.replies[3], "wait did not answer").text
        #expect(spokenOnStdout(status).contains("worker-parent=\(observed.processID)"),
                "the real worker did not run directly under the observed cowork: \(status)")

        let records = URL(fileURLWithPath: try #require(environment["COWORK_RECORDS"]))
        let stored = try #require(storedRecord(id, under: records),
                                  "the real cowork wrote no durable record for \(id)")
        let origin = try #require(stored["origin"] as? [String: Any],
                                  "the real dispatch record carries no origin object")
        let startedAt = try #require(origin["startedAt"] as? [String: Any],
                                     "the durable origin carries no exact start pair")

        #expect(origin["processID"] as? Int == Int(observed.processID),
                "the record names a different process from the cowork that accepted it")
        #expect(startedAt["seconds"] as? Int == Int(observed.startedAtSeconds))
        #expect(startedAt["microseconds"] as? Int == Int(observed.startedAtMicroseconds))
        #expect(origin["tmuxPane"] as? String == "%origin-journey",
                "the real composition root did not carry cowork's launch environment")
        let agentSession = try #require(origin["agentSession"] as? [String: Any],
                                        "the launched cowork did not record its agent session")
        #expect(agentSession["providerID"] as? String == "Codex")
        #expect(agentSession["nativeSessionID"] as? String == "live-agent")
        #expect(origin["workingDirectory"] as? String
                    == stage.root.resolvingSymlinksInPath().path,
                "the real composition root did not carry cowork's launch directory")
    }
}
