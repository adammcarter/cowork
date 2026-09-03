import Foundation
import Testing

/// THE BLANK LINE BETWEEN BLOCKS IS A LIST, AND THE DATA SAYS SO.
///
/// Three of cowork's answers are repeated blocks on the wire — `backend_list`,
/// `backend_models`, `dispatch_list` — and one of them nests: a model's efforts
/// belong to the `model-id` line above them, which is why the byte budget
/// refuses to cut between them.
///
/// ```
///   backend-id: zen          ┐
///   listing: catalogue       │  one block
///   model-count: 2           │
///   model-id: pine-5.6       ┐ │  and inside it, one model
///   model-default-effort: low│ │
///   model-effort: low        │ │
///   model-effort: max        ┘ │
///   model-id: pine-5.5       ──┘  and another, with no efforts at all
/// ```
///
/// A structured view that flattened those efforts to the backend would answer
/// "which efforts does this row take, anywhere" — which is not a question a
/// dispatch can be built from, because `effort` is named beside ONE model.
@Suite
struct RepeatedBlocksBecomeArraysJourney {
    private let stage: JourneyStage

    init() throws { stage = try JourneyStage() }

    private func executable(_ name: String, _ body: String) throws -> String {
        let path = stage.path("\(name)-program")
        try ("#!/bin/sh\n" + body + "\n").write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        return path
    }

    /// The structured content of one reply, or a recorded failure.
    private func data(_ reply: [String: Any]?, _ what: String) throws -> [String: Any] {
        let reply = try #require(reply, "`\(what)` never answered")
        #expect(!reply.isError, "`\(what)` refused: \(reply.text)")
        return try #require(reply["structuredContent"] as? [String: Any],
                            "`\(what)` answered with no structured content: \(reply.text)")
    }

    // MARK: One model's efforts stay under that model

    //: @use-case:catalogue.a_backends_models_are_a_list_and_each_models_efforts_stay_under_it
    @Test func `each backend is an element, each model is an element, and its efforts are its own`() throws {
        #expect(canaryIsAbsent)
        let program = try executable("conversing", """
            IFS= read -r first || exit 5
            printf '%s\\n' '{"id":0,"result":{}}'
            IFS= read -r second || exit 6
            printf '%s\\n' '{"id":1,"result":{"data":[{"id":"pine-5.6","isDefault":true,\
            "defaultReasoningEffort":"low","supportedReasoningEfforts":[{"reasoningEffort":"low"},\
            {"reasoningEffort":"max"}]},{"id":"pine-5.5"}]}}'
            """)
        let environment = try stage.configured("""
        [cli.zen]
        executable = "\(program)"
        args = ["{task}"]
        task_delivery = "argv"

        [cli.zen.models]
        source = "stdio_jsonrpc_model_list"
        args = []

        """)

        let replies = try ask([.initialize, .initialized,
                               .call(id: 2, "backend_models", [:])], environment: environment)
        let answer = try data(replies[2], "backend_models")

        let backends = try #require(answer["backends"] as? [[String: Any]], """
            the blank line between blocks is a LIST, and the data has to say so: \(answer)
            """)
        #expect(backends.count == 1, "one configured row, one element: \(backends)")
        let zen = try #require(backends.first)
        #expect(zen["backend-id"] as? String == "zen")
        #expect(zen["listing"] as? String == "catalogue")

        let models = try #require(zen["models"] as? [[String: Any]], """
            a row's models are a list of their own, not lines flattened into the row: \(zen)
            """)
        #expect(models.count == 2, "\(models)")
        #expect(models.map { $0["model-id"] as? String } == ["pine-5.6", "pine-5.5"], """
            the ids are the exact bytes a caller pastes back as `zen/<model-id>`, in order: \
            \(models)
            """)

        #expect(models[0]["model-effort"] as? [String] == ["low", "max"], """
            the efforts belong to the model whose line they follow. A repeated key is an ARRAY \
            because a JSON object cannot hold one key twice — and a caller reading the second \
            effort must not have to count lines for it: \(models[0])
            """)
        #expect(models[0]["model-default-effort"] as? String == "low", "\(models[0])")

        #expect(models[1]["model-effort"] == nil, """
            `pine-5.5` declares no efforts, so it states none. An empty array here would be the \
            data claiming cowork asked and the source said none: \(models[1])
            """)

        #expect(zen["model-effort"] == nil, """
            THE FLATTENING, REFUSED. An effort at the BACKEND would answer "which efforts does \
            this row take anywhere", and `effort` is named beside ONE model — so a caller \
            building a dispatch from it would send `max` at a model that wants `low`: \(zen)
            """)
        #expect(canaryIsAbsent)
    }

    // MARK: Every configured row is an element

    //: @use-case:capabilities.every_configured_row_is_an_element_of_a_list
    @Test func `backend_list answers a list of rows, each carrying its own facts`() throws {
        #expect(canaryIsAbsent)
        let worker = try stage.script("worker", "exit 0")
        let environment = try stage.configured("""
        [cli.alpha]
        executable = "/bin/sh"
        args = ["\(worker)", "{task}"]
        task_delivery = "argv"

        [cli.beta]
        executable = "/bin/sh"
        args = ["\(worker)", "{task}"]
        task_delivery = "argv"

        [provider.omlx]
        base_url = "http://127.0.0.1:1"
        kind = "openai_compatible"
        """)

        let replies = try ask([.initialize, .initialized,
                               .call(id: 2, "backend_list", [:])], environment: environment)
        let answer = try data(replies[2], "backend_list")

        let backends = try #require(answer["backends"] as? [[String: Any]], "\(answer)")
        #expect(backends.map { $0["backend-id"] as? String } == ["alpha", "beta", "omlx"], """
            three configured rows are three elements, in the order the wire renders them: \
            \(backends)
            """)
        // The response-level block is NOT a row, and never folded into one.
        #expect(answer["configuration-snapshot-revision"] is String, """
            the snapshot both the admission facts and the frozen pathnames came from is a fact \
            about the FILE, so it sits beside the rows rather than inside each of them: \(answer)
            """)
        #expect(answer["configuration-unimplemented"] is [Any], "\(answer)")
        #expect(canaryIsAbsent)
    }

    // MARK: A worker's tags are its own list

    //: @use-case:dispatch.enumeration.a_rows_tags_are_a_list_in_the_data
    @Test func `a listed row carries its labels as a list, not as a key stated twice`() throws {
        #expect(canaryIsAbsent)
        let worker = try stage.script("worker", "exit 0")
        let environment = try stage.configured(stage.backend("worker", running: worker))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "Group two workers under one label", "task": "ARRAYS: tagged",
                          "backend": "worker", "workspace": NSNull(),
                          "tags": ["Structured", "Card #1"]]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
            { _ in .call(id: 4, "dispatch_list", ["scope": "global"]) },
        ], environment: environment)

        let answer = try data(replies[4], "dispatch_list")
        let rows = try #require(answer["dispatches"] as? [[String: Any]], "\(answer)")
        let row = try #require(rows.first, "the page carried no row at all: \(answer)")
        let tags = try #require(row["tag-display"] as? [String], """
            the wire states `tag-display:` once per label, and an object cannot hold one key \
            twice — so the labels have to arrive as an array: \(row)
            """)
        // The FRAMED wire text, in both views, and that is the ruling rather
        // than an oversight: `list` says the exact values live behind
        // `dispatch_status`, and data carrying the raw bytes would repeal in
        // one view what the other still withholds.
        #expect(tags.map { $0.filter { !"\u{2068}\u{2069}".contains($0) } }
                    == ["Structured", "Card #1"],
                "the two labels, in the order they were given: \(tags)")
        #expect(canaryIsAbsent)
    }
}
