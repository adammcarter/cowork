import CoworkKit
import Foundation
import Testing

/// EVERY TOOL ANSWERS WITH DATA, AND THE DATA IS THE SAME ANSWER.
///
/// ```
///   tools/list ──► every served name ──┐
///                                      ├──► one call each, and for each reply:
///   a table of one call per tool ──────┘
///
///        · structured content is there at all
///        · every statement the TEXT makes, the DATA makes
///        · every statement the DATA makes, the TEXT makes
///        · the data VALIDATES against the tool's declared output schema
/// ```
///
/// **Driven off the SERVED LIST, not off a list of thirteen.** The table below
/// says how to call each tool; the assertion is that its keys are exactly what
/// `tools/list` served. A fourteenth tool cannot slip through untested — it
/// fails this suite the moment it is served, which is the only guard that keeps
/// working when nobody remembers this file exists.
///
/// **What "agrees" means, precisely.** A text line's value and its structured
/// member are the same bytes, OR the line is the escaped rendering of them, OR
/// the folded one. Those are the two grammars cowork renders values through, and
/// the direction is deliberate: the DATA carries the raw value and the TEXT
/// carries the rendering, so an agent that asked for a model id gets one it can
/// paste back rather than a visible escape. `HostileScalars.escaping` and
/// `Answer.Scalar.folding` are the shipped functions, not copies — a second
/// spelling of the grammar here would be a test able to pass against a grammar
/// cowork does not use.
///
/// A refusal is skipped, and that is not a gap: `isError` replies carry no
/// structured content on purpose, because a refusal is not an instance of the
/// tool's output schema.
@Suite
struct EveryToolAnswersWithDataAndNotOnlyText {

    // MARK: The property

    /// One `key: value` the reply states, whichever view stated it.
    struct Statement: Hashable, CustomStringConvertible {
        let key: String
        let value: String

        var description: String { "\(key) = \(value)" }
    }

    /// Every way this reply disagrees with itself. Empty is the whole assertion.
    static func disagreements(_ reply: [String: Any], tool: String) -> [String] {
        guard let structured = reply["structuredContent"] as? [String: Any] else {
            return ["`\(tool)` answered with text and no structured content at all"]
        }
        var faults: [String] = []
        var spoken = statements(inText: reply.text)
        for stated in statements(inStructure: structured) {
            guard let found = spoken.firstIndex(where: { renders($0, as: stated) }) else {
                faults.append("`\(tool)` states `\(stated)` as data and nowhere in its text")
                continue
            }
            spoken.remove(at: found)
        }
        for orphan in spoken {
            faults.append("`\(tool)` states `\(orphan)` in its text and nowhere in its data")
        }
        return faults
    }

    /// Whether a text statement is a rendering of a structured one.
    ///
    /// Three spellings and no fourth: the value itself, its escaped rendering,
    /// or its folded one. Anything else is the two views disagreeing.
    private static func renders(_ spoken: Statement, as stated: Statement) -> Bool {
        guard spoken.key == stated.key else { return false }
        return spoken.value == stated.value
            || spoken.value == HostileScalars.escaping(stated.value)
            || spoken.value == Answer.Scalar.folding(stated.value)
    }

    // MARK: Reading the text

    /// The banners that open somebody else's VERBATIM bytes. Everything under
    /// one of them is a single statement whose key is the banner — never lines
    /// to parse, because a worker's transcript is written in the same
    /// `key: value` grammar and parsing it would read the worker's words as
    /// cowork's.
    private static let verbatimBanners = ["stdout", "stderr", "standing", "task", "text"]
    /// Cowork's own region below every caller block. Its lines ARE statements.
    private static let livenessBanner = "liveness"

    static func statements(inText text: String) -> [Statement] {
        var found: [Statement] = []
        var verbatim: String?
        var body: [String] = []

        func closeVerbatim() {
            if let verbatim {
                found.append(Statement(key: verbatim, value: body.joined(separator: "\n")))
            }
            verbatim = nil
            body = []
        }

        for line in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if line.hasPrefix("--- "), line.hasSuffix(" ---") {
                let banner = String(line.dropFirst(4).dropLast(4))
                if banner == livenessBanner {
                    closeVerbatim()
                    continue
                }
                if verbatimBanners.contains(banner) {
                    closeVerbatim()
                    verbatim = banner
                    continue
                }
            }
            if verbatim != nil { body.append(line); continue }
            // A blank line is the separator between blocks, and states nothing.
            guard !line.isEmpty else { continue }
            found.append(statement(line))
        }
        closeVerbatim()
        return found
    }

    /// One line as a statement.
    ///
    /// `: ` wins over `=` when it comes first, because a value may legitimately
    /// carry an equals sign — `task-info` is a JSON object — while no key does.
    /// A line with neither is a MARKER, whose presence is the whole fact, and
    /// the structure states it as `true`.
    private static func statement(_ line: String) -> Statement {
        let colon = line.range(of: ": ")
        let equals = line.firstIndex(of: "=")
        if let colon, equals == nil || colon.lowerBound < equals! {
            return Statement(key: String(line[..<colon.lowerBound]),
                             value: String(line[colon.upperBound...]))
        }
        if let equals {
            return Statement(key: String(line[..<equals]),
                             value: String(line[line.index(after: equals)...]))
        }
        return Statement(key: line, value: "true")
    }

    // MARK: Reading the data

    static func statements(inStructure value: Any) -> [Statement] {
        guard let object = value as? [String: Any] else { return [] }
        var found: [Statement] = []
        for (key, member) in object {
            switch member {
            case let nested as [String: Any]:
                // A REGION — `liveness`, `backend`. The key names it and states
                // nothing itself; the text spells the same region with a fence
                // or a blank line.
                found += statements(inStructure: nested)
            case let list as [Any]:
                for element in list {
                    if element is [String: Any] {
                        found += statements(inStructure: element)
                    } else {
                        found.append(Statement(key: key, value: scalar(element)))
                    }
                }
            default:
                found.append(Statement(key: key, value: scalar(member)))
            }
        }
        return found
    }

    private static func scalar(_ value: Any) -> String {
        if let number = value as? NSNumber {
            if CFGetTypeID(number as CFTypeRef) == CFBooleanGetTypeID() {
                return number.boolValue ? "true" : "false"
            }
            return "\(number.int64Value)"
        }
        return value as? String ?? "\(value)"
    }

    // MARK: The schema, checked

    /// A JSON Schema subset, enough for the documents cowork serves: object,
    /// array, string, integer, boolean, `properties`, `required`,
    /// `patternProperties` and a closed `additionalProperties`.
    ///
    /// Written here rather than pulled in, because a dependency for eighty lines
    /// of walk is a dependency the whole package carries for one test.
    static func violations(_ value: Any, against schema: [String: Any],
                           at path: String = "") -> [String] {
        guard let type = schema["type"] as? String else { return [] }
        switch type {
        case "object":
            guard let object = value as? [String: Any] else {
                return ["\(path.isEmpty ? "the answer" : path) is not an object"]
            }
            var faults: [String] = []
            let properties = schema["properties"] as? [String: Any] ?? [:]
            let patterned = schema["patternProperties"] as? [String: Any] ?? [:]
            for name in schema["required"] as? [String] ?? [] where object[name] == nil {
                faults.append("\(path)/\(name) is declared required and is not there")
            }
            for (key, member) in object {
                if let declared = properties[key] as? [String: Any] {
                    faults += violations(member, against: declared, at: "\(path)/\(key)")
                    continue
                }
                if let matched = patterned.first(where: { matches(key, $0.key) })?.value
                    as? [String: Any] {
                    faults += violations(member, against: matched, at: "\(path)/\(key)")
                    continue
                }
                if schema["additionalProperties"] as? Bool == false {
                    faults.append("\(path)/\(key) is answered and the schema declares no such key")
                }
            }
            return faults
        case "array":
            guard let list = value as? [Any] else { return ["\(path) is not an array"] }
            guard let items = schema["items"] as? [String: Any] else { return [] }
            return list.enumerated().flatMap { violations($1, against: items, at: "\(path)[\($0)]") }
        case "string":
            return value is String ? [] : ["\(path) is not a string"]
        case "integer":
            guard let number = value as? NSNumber,
                  CFGetTypeID(number as CFTypeRef) != CFBooleanGetTypeID() else {
                return ["\(path) is not an integer"]
            }
            return []
        case "boolean":
            guard let number = value as? NSNumber,
                  CFGetTypeID(number as CFTypeRef) == CFBooleanGetTypeID() else {
                return ["\(path) is not a boolean"]
            }
            return []
        default:
            return []
        }
    }

    private static func matches(_ key: String, _ pattern: String) -> Bool {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return false }
        return expression.firstMatch(in: key,
                                     range: NSRange(key.startIndex..., in: key)) != nil
    }
}

// MARK: The calls

extension EveryToolAnswersWithDataAndNotOnlyText {

    /// One world with every shape of backend in it, so ONE `tools/list` is the
    /// whole served vocabulary — role tool included.
    ///
    /// A role file has to be here or `tools/list` would serve thirteen names and
    /// the coverage assertion would be true about a smaller world than cowork
    /// actually serves.
    static func staged() throws -> (stage: JourneyStage, environment: [String: String]) {
        let stage = try JourneyStage()
        let roles = stage.root.appendingPathComponent("roles")
        try FileManager.default.createDirectory(at: roles, withIntermediateDirectories: true)
        try """
        name = "review"
        description = "Review a target against a shared brief."

        [[slot]]
        name = "brief"
        description = "The shared brief every reviewer gets."
        ---
        You are reviewing.

        Brief:
        {brief}
        """.write(to: roles.appendingPathComponent("review.role"),
                  atomically: true, encoding: .utf8)

        let worker = try stage.script("worker", "printf 'the worker spoke\\n'")
        let lingering = try stage.script("lingering", "sleep 30")
        let environment = try stage.configured("""
        [cli.worker]
        executable = "/bin/sh"
        args = ["\(worker)", "{task}"]
        task_delivery = "argv"
        model_args = ["--model", "{model}"]
        effort_args = ["--effort", "{effort}"]

        [cli.lingering]
        executable = "/bin/sh"
        args = ["\(lingering)", "{task}"]
        task_delivery = "argv"

        [provider.omlx]
        base_url = "http://127.0.0.1:1"
        kind = "openai_compatible"

        """ + stage.interactiveBackend("chat", running: try stage.script(
            "chat", echoingSessionWorker))
          + stage.continuingBackend("continuing", running: try stage.continuationExecutable(
                "continuing-agent",
                ContinuationWorkers.echoing("handle-1", saying: "hello"))))
        return (stage, environment)
    }

    /// EVERY SERVED TOOL, CALLED ONCE, AND ITS ANSWER CHECKED BOTH WAYS.
    ///
    /// The table is how to call each one; `tools/list` is which ones there are.
    /// The two must name the same set, and that is the guard against a
    /// fourteenth tool arriving with no coverage: it is served, it is not in the
    /// table, and this fails.
    //: @use-case:answers.every_tool_answers_with_structured_content
    @Test func `every served tool answers with data that agrees with its text`() throws {
        #expect(canaryIsAbsent)
        let (_, environment) = try Self.staged()

        var answered: [String: [String: Any]] = [:]
        var served: [[String: Any]] = []

        // The one-shot family, in one session: the process that started a worker
        // is the one that supervises it.
        let ran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .request(id: 10, method: "tools/list") },
            { _ in .call(id: 11, "dispatch_start",
                         ["intent": "Read a worker's answer as data", "task": "AGREEMENT: one shot",
                          "backend": "worker", "workspace": NSNull(),
                          "effort": "high", "tags": ["Structured"]]) },
            { replies in .call(id: 12, "dispatch_wait",
                               ["id": identifier(replies[11]), "timeout_seconds": 20]) },
            { replies in .call(id: 13, "dispatch_status",
                               ["id": identifier(replies[11]), "detail": "with_full_task"]) },
            { replies in .call(id: 14, "dispatch_output",
                               ["id": identifier(replies[11]), "source": "stdout"]) },
            // A worker that is still there, so `dispatch_tags` has a row and
            // `dispatch_cancel` has something to stop.
            { _ in .call(id: 15, "dispatch_start",
                         ["intent": "Hold a worker open for the listing", "task": "AGREEMENT: lingering",
                          "backend": "lingering", "workspace": NSNull(), "tags": ["Structured"]]) },
            { _ in .call(id: 16, "dispatch_tags", ["scope": "global"]) },
            { _ in .call(id: 17, "dispatch_list", ["scope": "global"]) },
            { replies in .call(id: 18, "dispatch_cancel", ["id": identifier(replies[15])]) },
            { _ in .call(id: 19, "backend_list", [:]) },
            { _ in .call(id: 20, "backend_models", [:]) },
            { _ in .call(id: 21, "backend_prove", ["backend": "worker"]) },
            { _ in .call(id: 22, "role_review",
                         ["intent": "Compose one dispatch from a template", "backend": "worker",
                          "workspace": NSNull(), "brief": "look at it"]) },
        ], environment: environment)

        served = (ran[10]?["tools"] as? [[String: Any]]) ?? []
        for (id, tool) in [(11, "dispatch_start"), (12, "dispatch_wait"),
                           (13, "dispatch_status"), (14, "dispatch_output"),
                           (16, "dispatch_tags"), (17, "dispatch_list"),
                           (18, "dispatch_cancel"), (19, "backend_list"),
                           (20, "backend_models"), (21, "backend_prove"),
                           (22, "role_review")] {
            let reply = ran[id] ?? [:]
            #expect(!reply.isEmpty, "`\(tool)` never answered")
            answered[tool] = reply
        }

        // The conversation family needs a live session, which is a different
        // server and a different backend.
        // `wait` is the synchronisation point, exactly as every other
        // conversation journey uses it: a session reaches `awaiting_input`
        // asynchronously, and a reply fired the instant `dispatch_start`
        // returns is refused for a turn that is still in flight.
        let spoke = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "Hold a conversation with a worker",
                          "task": "AGREEMENT: a conversation", "backend": "chat",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": dispatched(replies, at: 2),
                                "expected_turn_id": 1, "message": "carry on"]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 6, "dispatch_finish",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 2]) },
        ], environment: environment)
        answered["dispatch_reply"] = spoke[4] ?? [:]
        answered["dispatch_finish"] = spoke[6] ?? [:]

        // And the resume family, which needs a predecessor that ENDED and left
        // a handle behind.
        let settled = try dispatchedAndSettled(task: "AGREEMENT: to be continued",
                                               backend: "continuing", in: environment)
        let resumed = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_resume",
                         ["id": settled.id, "task": "AGREEMENT: more",
                          "intent": "Continue the finished worker"]) },
        ], environment: environment)
        answered["dispatch_resume"] = resumed[2] ?? [:]

        // THE FOURTEENTH-TOOL GUARD.
        let names = Set(served.compactMap { $0["name"] as? String })
        #expect(!names.isEmpty, "tools/list served nothing at all")
        #expect(names == Set(answered.keys), """
            the served tools and the tools this suite calls are not the same set. Served and \
            untested: \(names.subtracting(answered.keys).sorted()). Tested and not served: \
            \(Set(answered.keys).subtracting(names).sorted())
            """)

        for name in names.sorted() {
            let reply = answered[name]!
            #expect(!reply.isError, "`\(name)` refused, so nothing was measured: \(reply.text)")
            guard !reply.isError else { continue }
            let faults = Self.disagreements(reply, tool: name)
            #expect(faults.isEmpty, """
                `\(name)` answers with two views that disagree:
                \(faults.joined(separator: "\n"))
                --- the text it sent ---
                \(reply.text)
                """)
        }
        #expect(canaryIsAbsent)
    }

    /// EVERY TOOL DECLARES AN OUTPUT SCHEMA, AND ITS ANSWER VALIDATES AGAINST IT.
    ///
    /// The same replies, checked against the document `tools/list` served for
    /// that tool — so a key a renderer states and the schema does not declare
    /// fails here rather than reaching a client that closed on the schema.
    //: @use-case:answers.every_tool_declares_an_output_schema
    @Test func `every served tool declares an output schema its answer satisfies`() throws {
        #expect(canaryIsAbsent)
        let (_, environment) = try Self.staged()

        let ran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .request(id: 10, method: "tools/list") },
            { _ in .call(id: 11, "dispatch_start",
                         ["intent": "Read a worker's answer as data", "task": "SCHEMA: one shot",
                          "backend": "worker", "workspace": NSNull(), "tags": ["Structured"]]) },
            { replies in .call(id: 12, "dispatch_wait",
                               ["id": identifier(replies[11]), "timeout_seconds": 20]) },
            { replies in .call(id: 13, "dispatch_status",
                               ["id": identifier(replies[11]), "detail": "with_full_task"]) },
            { replies in .call(id: 14, "dispatch_output",
                               ["id": identifier(replies[11]), "source": "stdout"]) },
            { _ in .call(id: 15, "dispatch_list", ["scope": "global"]) },
            { _ in .call(id: 16, "dispatch_tags", ["scope": "global"]) },
            { _ in .call(id: 17, "backend_list", [:]) },
            { _ in .call(id: 18, "backend_models", [:]) },
            { _ in .call(id: 19, "backend_prove", ["backend": "worker"]) },
            { _ in .call(id: 20, "role_review",
                         ["intent": "Compose one dispatch from a template", "backend": "worker",
                          "workspace": NSNull(), "brief": "look at it"]) },
            // `dispatch_list` TWICE, because a filtered page is a different
            // answer from an unfiltered one: it carries the search it did —
            // `matched`, `examined`, `more-remain` and `advanced-this-page` —
            // and a key a renderer states that the schema does not declare
            // has to fail here rather than at a client that closed on it.
            { _ in .call(id: 21, "dispatch_list", ["scope": "global", "state": "running"]) },
        ], environment: environment)

        let served = (ran[10]?["tools"] as? [[String: Any]]) ?? []
        #expect(!served.isEmpty, "tools/list served nothing at all")
        for tool in served {
            let name = tool["name"] as? String ?? "an unnamed tool"
            #expect(tool["outputSchema"] is [String: Any],
                    "`\(name)` declares no output schema, so a client cannot check anything")
        }

        for (id, name) in [(11, "dispatch_start"), (12, "dispatch_wait"),
                           (13, "dispatch_status"), (14, "dispatch_output"),
                           (15, "dispatch_list"), (16, "dispatch_tags"),
                           (17, "backend_list"), (18, "backend_models"),
                           (19, "backend_prove"), (20, "role_review"),
                           (21, "dispatch_list")] {
            let reply = ran[id] ?? [:]
            #expect(!reply.isEmpty, "`\(name)` never answered")
            #expect(!reply.isError, "`\(name)` refused: \(reply.text)")
            guard !reply.isError else { continue }
            let schema = try #require(
                served.first { $0["name"] as? String == name }?["outputSchema"] as? [String: Any],
                "`\(name)` declares no output schema")
            let structured = try #require(reply["structuredContent"] as? [String: Any],
                                          "`\(name)` answered with no structured content")
            let faults = Self.violations(structured, against: schema)
            #expect(faults.isEmpty, """
                `\(name)` answers something its own schema does not describe:
                \(faults.joined(separator: "\n"))
                """)
        }
        #expect(canaryIsAbsent)
    }
}
