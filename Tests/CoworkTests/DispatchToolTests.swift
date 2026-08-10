import Foundation
import Testing

/// The MCP surface, driven over real stdio against the built binary.
///
/// Nothing here imports CoworkKit or reaches inside the executable. The subject
/// is the wire: what a client actually sees when it asks. Everything about what
/// a dispatch MEANS is tested in CoworkKitTests, where it needs no transport.
@Suite
struct DispatchToolTests {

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
        // `follow_up` is the tenth, and ten is the number ADR 016 clause 2
        // fixes. It was the one member of that contract this build did not
        // serve, and a tool named in the contract and absent from the surface is
        // a caller reading the record and finding it cannot act on it.
        #expect(tools.toolNames.sorted()
            == ["cancel", "capabilities", "catalogue", "dispatch", "finish", "follow_up", "list",
                "output", "reply", "status", "wait"])

        let dispatch = try #require(tools.tool("dispatch"))
        let schema = try #require(dispatch["inputSchema"] as? [String: Any])
        #expect(schema["required"] as? [String] == ["task", "backend", "workspace"],
                "ADR 016 clause 2: a workspace is REQUIRED, and unconfined must be asked for")
        #expect(schema["additionalProperties"] as? Bool == false,
                "a key nobody declared is a key nobody reads")

        let properties = try #require(schema["properties"] as? [String: Any])
        #expect(properties.keys.sorted()
                    == ["backend", "interactive", "provision", "standing", "task", "workspace"], """
        `interactive`, `provision` and `standing` are DECLARED, so asking for a \
        conversation, a cowork-chosen fresh directory, or rules the worker re-reads \
        every turn is something a caller can do rather than a key that is silently \
        dropped. `additionalProperties` is false, so an argument missing from this \
        list is one no conformant client may send at all.
        """)
        #expect((properties["interactive"] as? [String: Any])?["type"] as? String == "boolean")
        #expect((properties["provision"] as? [String: Any])?["type"] as? String == "boolean")
        #expect((properties["provision"] as? [String: Any])?["default"] as? Bool == false)
        #expect((properties["task"] as? [String: Any])?["type"] as? String == "string")
        #expect((properties["backend"] as? [String: Any])?["type"] as? String == "string")
        #expect((properties["workspace"] as? [String: Any])?["type"] as? [String]
            == ["string", "null"], "a path, or null — and nothing else")
        #expect(dispatch["description"] != nil, "a tool nobody can read is a tool nobody calls")

        let status = try #require(tools.tool("status"))
        let statusSchema = try #require(status["inputSchema"] as? [String: Any])
        #expect(statusSchema["required"] as? [String] == ["id"])
        #expect(statusSchema["additionalProperties"] as? Bool == false)
        #expect(((statusSchema["properties"] as? [String: Any])?["id"]
            as? [String: Any])?["type"] as? String == "string")

        // The two tools a non-blocking dispatch made necessary. Without them a
        // caller holding an identifier for live work has no way to stop it and
        // no way to hold for its ending.
        let cancel = try #require(tools.tool("cancel"))
        let cancelSchema = try #require(cancel["inputSchema"] as? [String: Any])
        #expect(cancelSchema["required"] as? [String] == ["id"])
        #expect(cancelSchema["additionalProperties"] as? Bool == false)

        let wait = try #require(tools.tool("wait"))
        let waitSchema = try #require(wait["inputSchema"] as? [String: Any])
        #expect(waitSchema["required"] as? [String] == ["id"],
                "only the identifier: a caller that names no limit gets the standing one")
        #expect(waitSchema["additionalProperties"] as? Bool == false)
        #expect((waitSchema["properties"] as? [String: Any])?.keys.sorted()
            == ["id", "timeout_seconds"])
    }

    @Test func `the conversation tools both require the turn they are answering`() throws {
        // State gating is not enough and this is where the requirement has to
        // be structural: a delayed request whose expected turn were OPTIONAL
        // would pass the state check and land in a conversation that had moved
        // on. There is no absent, zero, wildcard or latest shortcut, so the
        // schema cannot let one be omitted.
        let replies = try ask([.initialize, .initialized,
                               .request(id: 2, method: "tools/list")],
                              environment: try sandbox(twoBackends))
        let tools = try #require(replies[2])

        let reply = try #require(tools.tool("reply"))
        let replySchema = try #require(reply["inputSchema"] as? [String: Any])
        #expect(replySchema["required"] as? [String] == ["id", "expected_turn_id", "message"])
        #expect(replySchema["additionalProperties"] as? Bool == false)
        let replyProperties = try #require(replySchema["properties"] as? [String: Any])
        #expect((replyProperties["expected_turn_id"] as? [String: Any])?["type"] as? String
            == "integer", "a concurrency token, and a number — never a word like `latest`")
        #expect(reply["description"] != nil, "a tool nobody can read is a tool nobody calls")

        let finish = try #require(tools.tool("finish"))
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
                               .call(id: 2, "dispatch",
                                     ["task": "work", "backend": "yes",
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

    @Test func `list declares a schema a caller can read, and no required argument`() throws {
        // The tool the enumeration journeys are written against had no schema
        // pinned anywhere: every one of them CALLS it, and none of them says
        // what it accepts. `dispatch`, `status`, `cancel` and `wait` are all
        // pinned above, and this one is the only tool a caller may call holding
        // nothing at all — which is the point of it.
        let replies = try ask([.initialize, .initialized,
                               .request(id: 2, method: "tools/list")],
                              environment: try sandbox(twoBackends))

        let tools = try #require(replies[2])
        let list = try #require(tools.tool("list"))
        let schema = try #require(list["inputSchema"] as? [String: Any])
        #expect((schema["required"] as? [String] ?? []).isEmpty,
                "a caller that holds no identifier is exactly who calls `list`")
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
        let replies = try ask([.initialize, .initialized, .call(id: 2, "list", [key: "1"])],
                              environment: try sandbox(twoBackends))

        let refused = try #require(replies[2])
        #expect(refused.isError, "`\(key)` was accepted and quietly ignored")
        #expect(refused.text.hasPrefix("refused: "),
                "a caller can branch on this without reading English: \(refused.text)")
    }

    @Test(arguments: ["number", "object", "array", "boolean", "absent"])
    func `a workspace that is neither a path nor null is refused, never read as unconfined`(
        shape: String
    ) throws {
        var arguments: [String: Any] = ["task": "work", "backend": "yes"]
        switch shape {
        case "number": arguments["workspace"] = 42
        case "object": arguments["workspace"] = ["path": "/tmp"]
        case "array": arguments["workspace"] = ["/tmp"]
        case "boolean": arguments["workspace"] = true
        default: break   // absent: the key is simply not there
        }
        // The widest grant there is must not be what you get by accident. A
        // value cowork cannot read is a request it cannot honour, and guessing
        // `unconfined` would hand a worker the whole machine.
        let replies = try ask([.initialize, .initialized, .call(id: 2, "dispatch", arguments)],
                              environment: try sandbox(twoBackends))

        let refused = try #require(replies[2])
        #expect(refused.isError)
        #expect(refused.text.hasPrefix("refused: "))
        #expect(refused.text.contains("workspace"))
    }

    @Test func `a refusal and a fault are told apart by more than their prose`() throws {
        // MCP has one word for "this did not work", so the distinction the ADRs
        // draw survives only if something machine-readable carries it.
        let replies = try ask([.initialize, .initialized,
                               .call(id: 2, "dispatch", ["task": "work", "backend": "absent",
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
        _ task: String, to backend: String, environment: [String: String]
    ) throws -> [String: Any] {
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": task, "backend": backend, "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 10]) },
        ], environment: environment)
        return try #require(replies[2])
    }

    @Test func `a dispatch returns an identifier and status reads it back`() throws {
        let environment = try sandbox(twoBackends)
        let dispatched = try dispatchAndWait("work", to: "yes", environment: environment)

        #expect(!dispatched.isError)
        let id = identifier(dispatched)
        #expect(id.hasPrefix("d_"))

        // A second process, reading the records the first one wrote — which is
        // the whole point of writing them down.
        let read = try ask([.initialize, .initialized, .call(id: 2, "status", ["id": id])],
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
                            .call(id: 2, "status", ["id": identifier(dispatched)])],
                           environment: environment)
        let status = try #require(read[2])
        #expect(status.text.contains("state: failed"))
        #expect(status.text.contains("exit=3"), "the measurement, not a diagnosis")
    }

    @Test func `status says what nobody has checked rather than leaving it out`() throws {
        // ADR 001 clause 7. An absent line reads as nothing to report, and
        // "nobody looked" is not nothing.
        let environment = try sandbox(twoBackends)
        let dispatched = try dispatchAndWait("work", to: "yes", environment: environment)
        let read = try ask([.initialize, .initialized,
                            .call(id: 2, "status", ["id": identifier(dispatched)])],
                           environment: environment)

        let status = try #require(read[2]).text
        #expect(status.contains("containment: unchecked"),
                "nothing verifies containment yet, and saying nothing would read as clean")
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
                            .call(id: 2, "status", ["id": identifier(dispatched)])],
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
                               .call(id: 2, "dispatch", ["task": "work", "backend": "absent", "workspace": NSNull()])],
                              environment: try sandbox(twoBackends))

        let refused = try #require(replies[2])
        #expect(refused.isError)
        #expect(refused.text.contains("no such backend: absent"))
        #expect(refused.text.contains("yes"), "and it names the real options")
    }

    @Test func `an empty task is refused before anything runs`() throws {
        let replies = try ask([.initialize, .initialized,
                               .call(id: 2, "dispatch", ["task": "", "backend": "yes", "workspace": NSNull()])],
                              environment: try sandbox(twoBackends))

        let refused = try #require(replies[2])
        #expect(refused.isError)
        #expect(refused.text.contains("empty task"))
    }

    @Test func `an unknown dispatch is refused by name`() throws {
        let replies = try ask([.initialize, .initialized,
                               .call(id: 2, "status", ["id": "d_never-existed"])],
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
        let replies = try ask([.initialize, .initialized, .call(id: 2, "dispatch", arguments)],
                              environment: try sandbox(twoBackends))

        #expect(try #require(replies[2]).isError)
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
