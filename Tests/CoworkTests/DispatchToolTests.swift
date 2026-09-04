import Foundation
import Testing

/// The MCP surface, driven over real stdio against the built binary.
///
/// Nothing here imports CoworkKit or reaches inside the executable. The subject
/// is the wire: what a client actually sees when it asks. Everything about what
/// a dispatch MEANS is tested in CoworkKitTests, where it needs no transport.
@Suite
struct DispatchToolTests {

    enum InvalidWorkspaceShape: String, CaseIterable, Sendable {
        case booleanFalse
        case zero
        case object
        case array
        case omitted

        func inserting(into arguments: inout [String: Any]) {
            switch self {
            case .booleanFalse: arguments["workspace"] = false
            case .zero: arguments["workspace"] = 0
            case .object: arguments["workspace"] = ["path": "/tmp"]
            case .array: arguments["workspace"] = ["/tmp"]
            case .omitted: break
            }
        }
    }

    enum LegacyProvisionShape: String, CaseIterable, Sendable {
        case nullWorkspace
        case absoluteWorkspace

        var workspace: Any {
            switch self {
            case .nullWorkspace: NSNull()
            case .absoluteWorkspace: "/abs"
            }
        }
    }

    private struct SideEffectSandbox {
        let root: URL
        let records: URL
        let workspaces: URL
        let sentinel: String
        let environment: [String: String]

        init() throws {
            let stage = try JourneyStage()
            let sentinel = stage.path("worker-started")
            let worker = try stage.script(
                "workspace-marker", "printf '%s %s\\n' \"$1\" \"$PWD\" >> '\(sentinel)'")

            root = stage.root
            records = URL(fileURLWithPath: stage.path("dispatches"), isDirectory: true)
            workspaces = records.appendingPathComponent("workspaces", isDirectory: true)
            self.sentinel = sentinel
            environment = try stage.configured(stage.backend("marker", running: worker))
        }

        func workspaceDirectories() -> [String] {
            let entries = (try? FileManager.default.contentsOfDirectory(
                at: workspaces, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
            return entries.filter {
                (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            }.map(\.lastPathComponent).sorted()
        }
    }

    private let workspaceUnionRefusal = """
        refused: dispatch_start needs workspace as null, "provisioned", or an absolute path \
        beginning with "/"; relative and "~" paths are not expanded
        """

    private func real(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    private func expectNoDispatchSideEffects(in sandbox: SideEffectSandbox) {
        #expect(dispatchDirectories(under: sandbox.records).isEmpty,
                "a refused request must not mint or persist a dispatch")
        #expect(!FileManager.default.fileExists(atPath: sandbox.sentinel),
                "the marker backend ran before the refusal")
        #expect(sandbox.workspaceDirectories() == ["quarantine", "reclaiming"],
                "the workspace root contains a dispatch directory")
        #expect(canaryIsAbsent)
    }

    /// A configuration and a records directory of this test's own, so nothing
    /// here can read — or write to — the user's real ones.
    private func sandbox(_ backends: String) throws -> [String: String] {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cowork-tool-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let configuration = directory.appendingPathComponent("config.toml")
        try backends.write(to: configuration, atomically: true, encoding: .utf8)
        return ["COWORK_CONFIG": configuration.path,
                "COWORK_RECORDS": directory.appendingPathComponent("dispatches").path]
    }

    /// One backend that succeeds and one that does not, both without needing
    /// any agent installed.
    private var twoBackends: String {
        """
        [cli.yes]
        executable = "/bin/sh"
        args = ["-c", "exit 0", "{task}"]
        task_delivery = "argv"

        [cli.no]
        executable = "/bin/sh"
        args = ["-c", "exit 3", "{task}"]
        task_delivery = "argv"
        """
    }

    // MARK: What a client is told exists

    @Test func `both tools appear with declared schemas`() throws {
        let replies = try ask([.initialize, .initialized,
                               .request(id: 2, method: "tools/list")],
                              environment: try sandbox(twoBackends))

        let tools = try #require(replies[2])
        // `reply` and `finish` join the surface with the live session: a
        // dispatch that stays alive between turns is unreachable without a way
        // to answer it and a way to end it, and ADR 016 clause 4 refuses an
        // operation by name rather than leaving it unserved.
        //
        // `output` joins it with sealed retention. `status` carries the last two
        // thousand bytes a worker said, which for a worker that emits fifty
        // megabytes and fails is the wrong two thousand bytes — reading the rest
        // needs a tool of its own, because it is paged, per channel, and answers
        // about a generation rather than about a record.
        //
        // Thirteen tools. The closed list is a deliberate tripwire: it moves only
        // when a tool is consciously added or removed from the surface. `hands`
        // is one of them; `tags` makes current worker groups discoverable.
        // Sorted alphabetically so a rename or
        // insertion is a one-line failure, not a silent reordering.
        #expect(tools.toolNames.sorted()
            == ["backend_list", "backend_models", "backend_prove",
                "dispatch_cancel", "dispatch_finish", "dispatch_list", "dispatch_output",
                "dispatch_reply", "dispatch_resume", "dispatch_start", "dispatch_status",
                "dispatch_tags", "dispatch_wait"])

        let dispatch = try #require(tools.tool("dispatch_start"))
        let schema = try #require(dispatch["inputSchema"] as? [String: Any])
        #expect(schema["required"] as? [String] == ["task", "backend", "workspace", "intent"],
                """
                ADR 016 clause 2: a workspace is REQUIRED, and unconfined must be asked for. \
                And the label is required beside it: a dispatch nobody named shows up on a \
                panel as an identifier and a backend, which is unrecognisable to the person \
                whose work it is.
                """)
        #expect(schema["additionalProperties"] as? Bool == false,
                "a key nobody declared is a key nobody reads")

        let properties = try #require(schema["properties"] as? [String: Any])
        #expect(properties.keys.sorted()
                    == ["backend", "effort", "intent", "interactive", "standing", "tags", "task",
                        "teardown", "tool_servers", "workers", "workspace"], """
        `effort`, `interactive`, `standing`, `tags`, `teardown`, `tool_servers` and `workers` are DECLARED. Provisioning is the exact \
        workspace token `provisioned`, never a second key that can contradict the workspace \
        choice. `additionalProperties` is false, so an argument missing from this list is \
        one no conformant client may send at all.
        """)
        #expect((properties["interactive"] as? [String: Any])?["type"] as? String == "boolean")
        #expect((properties["task"] as? [String: Any])?["type"] as? String == "string")
        #expect((properties["backend"] as? [String: Any])?["type"] as? String == "string")
        let tagDescription = (properties["tags"] as? [String: Any])?["description"] as? String ?? ""
        #expect(tagDescription.contains("five is a strong ceiling")
            && tagDescription.contains("Add more only"),
                "the schema teaches restraint without silently capping a justified group: \(tagDescription)")
        // The teardown object's shape, pinned the way `workspace`'s branches
        // are: ONE object whose `command` is required — an `on` list without
        // a command is unrepresentable at the schema, not refused later — and
        // whose `on` names only the six terminal states.
        let teardown = try #require(properties["teardown"] as? [String: Any])
        #expect(teardown["type"] as? String == "object")
        #expect(teardown["required"] as? [String] == ["command"])
        #expect(teardown["additionalProperties"] as? Bool == false)
        let teardownProperties = try #require(teardown["properties"] as? [String: Any])
        #expect(teardownProperties.keys.sorted() == ["command", "on"])
        let teardownCommand = try #require(teardownProperties["command"] as? [String: Any])
        #expect(teardownCommand["type"] as? String == "array")
        #expect((teardownCommand["items"] as? [String: Any])?["type"] as? String == "string")
        let teardownOn = try #require(teardownProperties["on"] as? [String: Any])
        #expect(teardownOn["type"] as? String == "array")
        let teardownEndings = try #require(teardownOn["items"] as? [String: Any])
        #expect(teardownEndings["type"] as? String == "string")
        #expect(teardownEndings["enum"] as? [String]
                    == ["succeeded", "failed", "cancelled", "needs_input", "blocked",
                        "timed_out"])
        let workspace = try #require(properties["workspace"] as? [String: Any])
        #expect(workspace.keys.sorted() == ["description", "oneOf"])
        let branches = try #require(workspace["oneOf"] as? [[String: Any]])
        #expect(branches.count == 3)
        #expect(branches[0].keys.sorted() == ["type"])
        #expect(branches[0]["type"] as? String == "null")
        #expect(branches[1].keys.sorted() == ["enum", "type"])
        #expect(branches[1]["type"] as? String == "string")
        #expect(branches[1]["enum"] as? [String] == ["provisioned"])
        #expect(branches[2].keys.sorted() == ["pattern", "type"])
        #expect(branches[2]["type"] as? String == "string")
        #expect(branches[2]["pattern"] as? String == "^/")
        #expect(dispatch["description"] != nil, "a tool nobody can read is a tool nobody calls")

        let status = try #require(tools.tool("dispatch_status"))
        let statusSchema = try #require(status["inputSchema"] as? [String: Any])
        #expect(statusSchema["required"] as? [String] == ["id"])
        #expect(statusSchema["additionalProperties"] as? Bool == false)
        #expect(((statusSchema["properties"] as? [String: Any])?["id"]
            as? [String: Any])?["type"] as? String == "string")

        // The two tools a non-blocking dispatch made necessary. Without them a
        // caller holding an identifier for live work has no way to stop it and
        // no way to hold for its ending.
        let cancel = try #require(tools.tool("dispatch_cancel"))
        let cancelSchema = try #require(cancel["inputSchema"] as? [String: Any])
        #expect(cancelSchema["required"] as? [String] == ["id"])
        #expect(cancelSchema["additionalProperties"] as? Bool == false)

        let wait = try #require(tools.tool("dispatch_wait"))
        let waitSchema = try #require(wait["inputSchema"] as? [String: Any])
        #expect(waitSchema["required"] as? [String] == ["id"],
                "only the identifier: a caller that names no limit gets the standing one")
        #expect(waitSchema["additionalProperties"] as? Bool == false)
        #expect((waitSchema["properties"] as? [String: Any])?.keys.sorted()
            == ["id", "timeout_seconds"])
    }

    @Test func `the conversation tools both name the thing they are answering`() throws {
        // State gating is not enough and this is where the requirement has to
        // be structural: a delayed request whose expected turn were OPTIONAL
        // would pass the state check and land in a conversation that had moved
        // on. There is no absent, zero, wildcard or latest shortcut, so the
        // schema cannot let one be omitted.
        //
        // **`dispatch_reply` now answers TWO different things, and its schema
        // says so by listing neither in `required`.** A turn belongs to a
        // conversation; `answers_question` belongs to a worker that stopped on
        // `ask_parent` mid-run, which has no conversation, no driver and no
        // turn. The rule did not weaken — it is still exactly one, and the
        // handler refuses both-or-neither by name — but "exactly one of two" is
        // a shape this vocabulary does not express, and a `required` list
        // naming one of them would be a schema that forbids the other. The
        // requirement is tested where it is applied, in
        // `AParentAnswersItsChildsQuestionJourney`.
        let replies = try ask([.initialize, .initialized,
                               .request(id: 2, method: "tools/list")],
                              environment: try sandbox(twoBackends))
        let tools = try #require(replies[2])

        let reply = try #require(tools.tool("dispatch_reply"))
        let replySchema = try #require(reply["inputSchema"] as? [String: Any])
        #expect(replySchema["required"] as? [String] == ["id", "message"])
        #expect(replySchema["additionalProperties"] as? Bool == false)
        let replyProperties = try #require(replySchema["properties"] as? [String: Any])
        #expect(replyProperties.keys.sorted()
            == ["answers_question", "expected_turn_id", "id", "message"])
        #expect((replyProperties["expected_turn_id"] as? [String: Any])?["type"] as? String
            == "integer", "a concurrency token, and a number — never a word like `latest`")
        #expect((replyProperties["answers_question"] as? [String: Any])?["type"] as? String
            == "integer", "and so is a question's number, for the same reason")
        #expect(reply["description"] != nil, "a tool nobody can read is a tool nobody calls")

        let finish = try #require(tools.tool("dispatch_finish"))
        let finishSchema = try #require(finish["inputSchema"] as? [String: Any])
        #expect(finishSchema["required"] as? [String] == ["id", "expected_turn_id"],
                "finish carries no message: it closes the conversation, it does not add to it")
        #expect(finishSchema["additionalProperties"] as? Bool == false)
        #expect((finishSchema["properties"] as? [String: Any])?.keys.sorted()
            == ["expected_turn_id", "id"])
    }

    @Test(arguments: ["interactive", "sesion", "expected_turn_id"])
    func `a dispatch argument nobody declared is refused rather than ignored`(
        key: String
    ) throws {
        // The gap the session slice cannot be built over. `list` and
        // `capabilities` both refuse a stray key by name; `dispatch` reads the
        // three it knows and passes silently over everything else — so a caller
        // that asked for a CONVERSATION, against a build that does not serve
        // one, would be given an ordinary one-shot dispatch and an identifier,
        // and would never learn the difference. ADR 016 clause 4 forbids
        // exactly that silent degradation.
        //
        // `interactive` is included on purpose: once it is declared this row
        // stops testing the stray-key arm for that spelling and starts testing
        // that a declared key is honoured, which the schema test above pins.
        let replies = try ask([.initialize, .initialized,
                               .call(id: 2, "dispatch_start",
                                     ["intent": "a journey dispatch", "task": "work", "backend": "yes",
                                      "workspace": NSNull(), key: "1"])],
                              environment: try sandbox(twoBackends))

        let answered = try #require(replies[2])
        if key == "interactive" {
            #expect(answered.isError, "a string is not a boolean: \(answered.text)")
        } else {
            #expect(answered.isError, "`\(key)` was accepted and quietly ignored")
            #expect(answered.text.hasPrefix("refused: "), "\(answered.text)")
        }
    }

    @Test func `list declares a schema a caller can read, requiring only scope`() throws {
        // The tool the enumeration journeys are written against had no schema
        // pinned anywhere: every one of them CALLS it, and none of them says
        // what it accepts. `dispatch`, `status`, `cancel` and `wait` are all
        // pinned above, and this one is the only tool a caller may call holding
        // no IDENTIFIER — which is the point of it.
        //
        // It required nothing until ADR 034. What `scope` asks for is not an
        // identifier but a decision: which view, when neither is safe to pick
        // on the caller's behalf. `AListingMustSayWhichScopeJourney` holds the
        // vocabulary and the refusal; this keeps the schema pinned beside the
        // other eleven tools.
        let replies = try ask([.initialize, .initialized,
                               .request(id: 2, method: "tools/list")],
                              environment: try sandbox(twoBackends))

        let tools = try #require(replies[2])
        let list = try #require(tools.tool("dispatch_list"))
        let schema = try #require(list["inputSchema"] as? [String: Any])
        #expect(schema["required"] as? [String] == ["scope"],
                "ADR 034 clause 1: `scope` is required, and it is the only required argument")
        #expect(schema["additionalProperties"] as? Bool == false,
                "a key nobody declared is a key nobody reads")

        let properties = try #require(schema["properties"] as? [String: Any])
        #expect((properties["cursor"] as? [String: Any])?["type"] as? String == "string",
                "the continuation is a value the caller hands back exactly as it was given")
        #expect((properties["max_rows"] as? [String: Any])?["type"] as? String == "integer",
                "and a page size is a count")
        #expect(list["description"] != nil, "a tool nobody can read is a tool nobody calls")
    }

    @Test(arguments: ["scapegoat", "scope_", "limit"])
    func `list refuses an argument nobody declared rather than ignoring it`(key: String) throws {
        // ADR 016 clause 4: cowork never silently degrades an operation. A
        // caller that asked for a narrowing cowork does not offer, or spelt
        // `max_rows` the way another tool spells it, must be told — accepting
        // the call and enumerating the whole root instead is the failure that
        // matters here, because the answer looks entirely reasonable.
        //
        // The call carries a valid `scope`, so the refusal is provably about
        // the stray key: without it a build that had simply forgotten the key
        // check would still be refused, for the missing required argument, and
        // this would be green against the wrong contract.
        let replies = try ask([.initialize, .initialized,
                               .call(id: 2, "dispatch_list", ["scope": "global", key: "1"])],
                              environment: try sandbox(twoBackends))

        let refused = try #require(replies[2])
        #expect(refused.isError, "`\(key)` was accepted and quietly ignored")
        #expect(refused.text.hasPrefix("refused: "),
                "a caller can branch on this without reading English: \(refused.text)")
        #expect(refused.text.contains("`\(key)` is not an argument it declares"),
                "the refusal names the key that was not declared: \(refused.text)")
    }

//: @use-case:dispatch.start.workspace_is_a_three_branch_union
    @Test func `null workspace decodes as no directory action`() throws {
        #expect(canaryIsAbsent)
        let sandbox = try SideEffectSandbox()
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "null", "backend": "marker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 10]) },
        ], environment: sandbox.environment)

        #expect(try #require(replies[2]).isError == false)
        #expect(try #require(replies[3]).text.contains("workspace: none applied"))
        #expect(dispatchDirectories(under: sandbox.records).count == 1)
        #expect(sandbox.workspaceDirectories() == ["quarantine", "reclaiming"],
                "null must not create a cowork-provisioned directory")
        #expect(FileManager.default.fileExists(atPath: sandbox.sentinel))
        #expect(canaryIsAbsent)
    }

    @Test(arguments: InvalidWorkspaceShape.allCases)
    func `a non-string non-null or omitted workspace is refused before side effects`(
        shape: InvalidWorkspaceShape
    ) throws {
        #expect(canaryIsAbsent)
        let sandbox = try SideEffectSandbox()
        var arguments: [String: Any] = ["task": "work", "backend": "marker"]
        shape.inserting(into: &arguments)

        let replies = try ask([.initialize, .initialized, .call(id: 2, "dispatch_start", arguments)],
                              environment: sandbox.environment)

        let refused = try #require(replies[2])
        #expect(refused.isError)
        #expect(refused.text.hasPrefix("refused: "))
        #expect(refused.text.contains("null"))
        #expect(refused.text.contains("provisioned"))
        #expect(refused.text.contains("absolute"))
        expectNoDispatchSideEffects(in: sandbox)
    }

    @Test(arguments: ["Provisioned", "provisioned ", "", "~/x", "~", " /tmp",
                      "\n/tmp", "／tmp"])
    func `an invalid workspace string is refused before side effects`(workspace: String) throws {
        #expect(canaryIsAbsent)
        let sandbox = try SideEffectSandbox()
        let replies = try ask([
            .initialize, .initialized,
            .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": "work", "backend": "marker",
                                       "workspace": workspace]),
        ], environment: sandbox.environment)

        let refused = try #require(replies[2])
        #expect(refused.isError)
        #expect(refused.text == workspaceUnionRefusal)
        expectNoDispatchSideEffects(in: sandbox)
    }

    @Test func `the relative workspace refusal names the union exactly`() throws {
        #expect(canaryIsAbsent)
        let sandbox = try SideEffectSandbox()
        let replies = try ask([
            .initialize, .initialized,
            .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": "work", "backend": "marker",
                                       "workspace": "foo/bar"]),
        ], environment: sandbox.environment)

        let refused = try #require(replies[2])
        #expect(refused.isError)
        #expect(refused.text == workspaceUnionRefusal)
        expectNoDispatchSideEffects(in: sandbox)
    }

    @Test func `absolute workspace boundary values decode as grants`() throws {
        #expect(canaryIsAbsent)
        let sandbox = try SideEffectSandbox()
        let paths = ["/", sandbox.root.path]

        for (index, path) in paths.enumerated() {
            let replies = try converse([
                { _ in .initialize },
                { _ in .initialized },
                { _ in .call(id: 2, "dispatch_start",
                             ["intent": "a journey dispatch", "task": "grant-\(index)", "backend": "marker",
                              "workspace": path]) },
                { replies in .call(id: 3, "dispatch_wait",
                                   ["id": identifier(replies[2]), "timeout_seconds": 10]) },
            ], environment: sandbox.environment)

            #expect(try #require(replies[2]).isError == false,
                    "the absolute workspace \(path) was not decoded as a grant")
            #expect(try #require(replies[3]).text.contains("state: succeeded"))
        }

        let marks = try String(contentsOfFile: sandbox.sentinel, encoding: .utf8)
            .split(separator: "\n")
            .map { line in
                let fields = line.split(separator: " ", maxSplits: 1)
                let task = try #require(fields.first)
                let pwd = try #require(fields.dropFirst().first)
                return (task: String(task), pwd: String(pwd))
            }
        #expect(marks.map(\.task) == ["grant-0", "grant-1"])
        for (mark, path) in zip(marks, paths) {
            #expect(real(mark.pwd) == real(path),
                    "the worker for \(mark.task) started in \(mark.pwd), not \(path)")
        }
        #expect(dispatchDirectories(under: sandbox.records).count == 2)
        #expect(sandbox.workspaceDirectories() == ["quarantine", "reclaiming"],
                "a caller grant never creates a cowork-provisioned directory")
        #expect(canaryIsAbsent)
    }

    @Test func `an absolute path ending in provisioned is decoded as a grant`() throws {
        #expect(canaryIsAbsent)
        #expect(!FileManager.default.fileExists(atPath: "/abs/provisioned"),
                "the characterization requires its absolute grant to be absent")
        let sandbox = try SideEffectSandbox()
        let replies = try ask([
            .initialize, .initialized,
            .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": "work", "backend": "marker",
                                       "workspace": "/abs/provisioned"]),
        ], environment: sandbox.environment)

        let refused = try #require(replies[2])
        #expect(refused.isError)
        #expect(refused.text.contains("unusable workspace"),
                "the value must reach grant resolution, where the absent directory is refused")
        #expect(refused.text != workspaceUnionRefusal,
                "the suffix `provisioned` must not take over an absolute path")
        expectNoDispatchSideEffects(in: sandbox)
    }

    @Test(arguments: LegacyProvisionShape.allCases)
    func `the deleted provision key is refused as stray before side effects`(
        shape: LegacyProvisionShape
    ) throws {
        #expect(canaryIsAbsent)
        let sandbox = try SideEffectSandbox()
        let replies = try ask([
            .initialize, .initialized,
            .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": "work", "backend": "marker",
                                       "workspace": shape.workspace, "provision": true]),
        ], environment: sandbox.environment)

        let refused = try #require(replies[2])
        #expect(refused.isError)
        #expect(refused.text.contains("`provision` is not an argument it declares"),
                "the deleted key must stop at the declared-keys gate: \(refused.text)")
        expectNoDispatchSideEffects(in: sandbox)
    }

    @Test func `provisioned requests provisioning and is never treated as a relative path`() throws {
        #expect(canaryIsAbsent)
        let sandbox = try SideEffectSandbox()
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "token", "backend": "marker",
                          "workspace": "provisioned"]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 10]) },
        ], environment: sandbox.environment)

        let accepted = try #require(replies[2])
        #expect(!accepted.isError)
        let id = identifier(accepted)
        let expected = sandbox.workspaces.appendingPathComponent(id, isDirectory: true)
        #expect(try #require(replies[3]).text.contains("workspace: \(expected.path)"),
                "the token must choose cowork's root, never resolve relative to its cwd")
        #expect(sandbox.workspaceDirectories() == [id, "quarantine", "reclaiming"].sorted())
        #expect(dispatchDirectories(under: sandbox.records).map(\.lastPathComponent) == [id])
        #expect(FileManager.default.fileExists(atPath: sandbox.sentinel),
                "the worker actually ran in the selected workspace")
        #expect(canaryIsAbsent)
    }
//: @use-case:end dispatch.start.workspace_is_a_three_branch_union

    @Test func `a refusal and a fault are told apart by more than their prose`() throws {
        // MCP has one word for "this did not work", so the distinction the ADRs
        // draw survives only if something machine-readable carries it.
        let replies = try ask([.initialize, .initialized,
                               .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": "work", "backend": "absent",
                                                         "workspace": NSNull()])],
                              environment: try sandbox(twoBackends))

        #expect(try #require(replies[2]).text.hasPrefix("refused: "),
                "a caller can branch on this without reading English")
    }

    // MARK: Calling them

    /// Dispatch one task and hold, in ONE session, until it is finished with.
    ///
    /// One session throughout because `dispatch` answers while the worker is
    /// still going: the process that started the worker is the one supervising
    /// it, and asking a second process about a dispatch the first was still
    /// running would be asking about work whose owner had just been taken away.
    /// The `dispatch` reply is what comes back, and `wait` is what makes the
    /// ending a fact rather than a race.
    private func dispatchAndWait(
        _ task: String, to backend: String, environment: [String: String], tags: [String]? = nil
    ) throws -> [String: Any] {
        var arguments: [String: Any] = [
            "intent": "a journey dispatch", "task": task, "backend": backend, "workspace": NSNull(),
        ]
        if let tags { arguments["tags"] = tags }
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start", arguments) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 10]) },
        ], environment: environment)
        return try #require(replies[2])
    }

    @Test func `allows a justified grouping to exceed the five-tag guidance without a hidden cap`() throws {
        let environment = try sandbox(twoBackends)
        let tags = ["Release", "Migration", "Records", "Compatibility", "Recovery", "Verification"]
        let dispatched = try dispatchAndWait("work", to: "yes", environment: environment, tags: tags)

        #expect(!dispatched.isError,
                "five is guidance, not a transport limit for a concrete grouping: \(dispatched.text)")
        let listed = try ask([.initialize, .initialized,
                              .call(id: 2, "dispatch_list", ["scope": "global", "tag": "Verification"])],
                             environment: environment)
        let page = try #require(listed[2])
        #expect(!page.isError && page.text.contains("id: \(identifier(dispatched))"),
                "the sixth tag survives dispatch and exact filtering: \(page.text)")
        for tag in tags {
            #expect(page.text.contains("tag-display: ⁨\(tag)⁩"),
                    "the record preserved every grouping label: \(page.text)")
        }
    }

    @Test func `a dispatch returns an identifier and status reads it back`() throws {
        let environment = try sandbox(twoBackends)
        let dispatched = try dispatchAndWait("work", to: "yes", environment: environment)

        #expect(!dispatched.isError)
        let id = identifier(dispatched)
        #expect(id.hasPrefix("d_"))

        // A second process, reading the records the first one wrote — which is
        // the whole point of writing them down.
        let read = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                           environment: environment)
        let status = try #require(read[2])
        #expect(!status.isError)
        #expect(status.text.contains("state: succeeded"))
        #expect(status.text.contains("backend: yes"))
    }

    @Test func `a failing job comes back failed, not as an error`() throws {
        // The distinction that matters most on this surface: cowork did its job
        // perfectly, the worker did not do its own. Reporting `isError` would
        // tell an orchestrating agent that cowork is broken.
        let environment = try sandbox(twoBackends)
        let dispatched = try dispatchAndWait("work", to: "no", environment: environment)

        #expect(!dispatched.isError, "the dispatch succeeded; the work failed")

        let read = try ask([.initialize, .initialized,
                            .call(id: 2, "dispatch_status", ["id": identifier(dispatched)])],
                           environment: environment)
        let status = try #require(read[2])
        #expect(status.text.contains("state: failed"))
        #expect(status.text.contains("exit=3"), "the measurement, not a diagnosis")
    }

    @Test func `status says what the survey established rather than leaving it out`() throws {
        // ADR 001 clause 7. An absent line reads as nothing to report, and a
        // survey's answer is not nothing — the line carries what the ending
        // established, earned by the discovery that ran at the reap.
        let environment = try sandbox(twoBackends)
        let dispatched = try dispatchAndWait("work", to: "yes", environment: environment)
        let read = try ask([.initialize, .initialized,
                            .call(id: 2, "dispatch_status", ["id": identifier(dispatched)])],
                           environment: environment)

        let status = try #require(read[2]).text
        #expect(status.contains("containment: clean"),
                "the survey ran at this ending and found nothing, and the record says exactly that")
        // `output` used to be an unconditional `pending` — a placeholder for a
        // question nothing could answer. It is answerable now, so it is answered.
        #expect(status.contains("output: complete"))
    }

    @Test func `status hands back what the worker actually said`() throws {
        // The gap that made this unusable for its own purpose: a caller could
        // learn whether a job worked and never what it produced.
        let environment = try sandbox("""
        [cli.speaks]
        executable = "/bin/sh"
        args = ["-c", "printf 'the answer'; printf 'a warning' >&2", "{task}"]
        task_delivery = "argv"
        """)
        let dispatched = try dispatchAndWait("work", to: "speaks", environment: environment)
        let read = try ask([.initialize, .initialized,
                            .call(id: 2, "dispatch_status", ["id": identifier(dispatched)])],
                           environment: environment)

        let status = try #require(read[2]).text
        #expect(status.contains("the answer"))
        #expect(status.contains("a warning"))
        #expect(status.contains("--- stdout ---") && status.contains("--- stderr ---"),
                "labelled and apart, because which channel said a thing is part of what it means")
    }

    // MARK: Being told no

    @Test func `a refusal comes back carrying the message CoworkKit wrote`() throws {
        let replies = try ask([.initialize, .initialized,
                               .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": "work", "backend": "absent", "workspace": NSNull()])],
                              environment: try sandbox(twoBackends))

        let refused = try #require(replies[2])
        #expect(refused.isError)
        #expect(refused.text.contains("no such backend: absent"))
        #expect(refused.text.contains("yes"), "and it names the real options")
    }

    @Test func `an empty task is refused before anything runs`() throws {
        let replies = try ask([.initialize, .initialized,
                               .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": "", "backend": "yes", "workspace": NSNull()])],
                              environment: try sandbox(twoBackends))

        let refused = try #require(replies[2])
        #expect(refused.isError)
        #expect(refused.text.contains("empty task"))
    }

    @Test func `an unknown dispatch is refused by name`() throws {
        let replies = try ask([.initialize, .initialized,
                               .call(id: 2, "dispatch_status", ["id": "d_never-existed"])],
                              environment: try sandbox(twoBackends))

        let refused = try #require(replies[2])
        #expect(refused.isError)
        #expect(refused.text.contains("no such dispatch: d_never-existed"))
    }

    @Test func `an unknown tool is refused by name`() throws {
        // A name the surface really does not have is the only thing that tests
        // the default arm at all — and it must be one that can NEVER become a
        // tool. This test used `resume`, which ADR 031 has just made a real
        // name: the day it is served, this stops testing the unknown arm and
        // starts calling a live tool while still asserting a refusal. A
        // deliberate nonsense verb cannot be overtaken that way.
        let replies = try ask([.initialize, .initialized,
                               .call(id: 2, "telepathy", ["id": "d_1"])],
                              environment: try sandbox(twoBackends))

        let refused = try #require(replies[2])
        #expect(refused.isError)
        #expect(refused.text.contains("telepathy"),
                "a caller sees which tool they asked for, not a bare unknown-method")
    }

    @Test(arguments: [["backend": "yes"], ["task": "work"], [:]])
    func `a call missing a required argument is refused rather than guessed at`(
        arguments: [String: String]
    ) throws {
        let replies = try ask([.initialize, .initialized, .call(id: 2, "dispatch_start", arguments)],
                              environment: try sandbox(twoBackends))

        #expect(try #require(replies[2]).isError)
    }

    /// **The whole call, minus the one thing that says what it is for.**
    ///
    /// This is the shape a caller who has dispatched a hundred times sends, and
    /// it is the case the parameterised test above cannot reach — those three
    /// are missing so much that any gate would refuse them. A dispatch that
    /// runs without a label is work that shows up on a panel as an identifier
    /// and a backend, which is unrecognisable to the person it was started for,
    /// and by then the dispatch is already running.
    @Test func `a dispatch that says what to do but not what it is for is refused`() throws {
        let replies = try ask([.initialize, .initialized,
                               .call(id: 2, "dispatch_start",
                                     ["task": "audit the placement engine",
                                      "backend": "yes",
                                      "workspace": NSNull()])],
                              environment: try sandbox(twoBackends))

        let refused = try #require(replies[2])
        #expect(refused.isError)
        #expect(refused.text.contains("intent"), """
        The refusal has to NAME the argument — a caller reading "dispatch needs an intent" fixes \
        it, and one reading a generic refusal goes looking at the task and the backend: \
        \(refused.text)
        """)
        #expect(refused.text.contains("TITLE"), """
        And it has to say what a good one looks like, or the caller supplies a paragraph and \
        meets the ceiling next: \(refused.text)
        """)
        // Lower-case examples produced lower-case slugs: an agent reads an
        // example as a format. The refusal names the case rather than only
        // demonstrating it.
        #expect(refused.text.contains("Sentence case"), """
        The refusal has to say how a title is WRITTEN, or the answer comes back as \
        `chasing-the-token-bug`, which is a machine's spelling of a human's line: \(refused.text)
        """)
        // The refusal that only DESCRIBED the argument got `lane epic-lifecycle on
        // card #273` back — every word true, none of it meaning anything to
        // somebody who was not in the room. So it names the failure too.
        #expect(refused.text.contains("CHANGED"), """
        The refusal has to say name-the-outcome, not name-the-mechanism. Without it a caller \
        labels the work with its ticket, its branch or its file, all of which are things it \
        already knows and the reader cannot look up: \(refused.text)
        """)
    }

    // MARK: Refusing to serve at all

    @Test func `a configuration it cannot read stops the server rather than narrowing it`() throws {
        // ADR 005 clause 2: a global configuration error prevents
        // initialisation. Serving a smaller set of backends and saying nothing
        // is how a project silently loses the agent it meant to use.
        //
        // Both paths are sandboxed even though the configuration is the
        // subject: an unsandboxed records path would have this test creating
        // directories in the user's real ~/.cowork on its way to failing.
        var environment = try sandbox(twoBackends)
        environment["COWORK_CONFIG"] = FileManager.default.temporaryDirectory
            .appendingPathComponent("cowork-absent-\(UUID().uuidString).toml").path

        let outcome = try run([.initialize, .initialized,
                               .request(id: 2, method: "tools/list")],
                              environment: environment)

        #expect(outcome.replies[2] == nil, "nothing answers")
        #expect(outcome.exitStatus == 78,
                "and the reason is that it exited EX_CONFIG, not that it hung or died quietly")
    }

    @Test func `a records directory it cannot create stops the server too`() throws {
        // A dispatch cowork could never write down is one it must not accept.
        // Finding that out on the first call would mean having already run it.
        var environment = try sandbox(twoBackends)
        environment["COWORK_RECORDS"] = "/dev/null/dispatches"

        let outcome = try run([.initialize, .initialized,
                               .request(id: 2, method: "tools/list")],
                              environment: environment)

        #expect(outcome.replies[2] == nil)
        #expect(outcome.exitStatus == 73, "EX_CANTCREAT")
    }
}
