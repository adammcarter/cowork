import Foundation
import Testing

/// **v2 serves eleven tools and must now serve thirteen.** A tool nobody lists is
/// a tool no agent can find, and this one exists to be found by an agent that
/// has just been told a backend is admitted — and still cannot know whether
/// dispatching will produce work or silence.
///
/// ```
///   backend               REQUIRED   one named row. Probing every row is a
///                                    fleet operation; ADR 016 clause 13
///                                    forbids fleet tools. Deliberate
///                                    departure from `capabilities` and
///                                    `catalogue`, which both allow "all rows".
///   additionalProperties  false      a key nobody declares is refused BY NAME
/// ```
///
/// The schema half is the one that has bitten this build before. Every tool here
/// refuses an undeclared key rather than passing over it, for the reason ADR 016
/// clause 4 gives: a caller who misspells the only argument must learn that
/// rather than get an unacknowledged probe under a different meaning.
///
/// **The tool counts in the tenth and eleventh schema journeys say thirteen
/// once this tool lands.** Those assertions are deliberate tripwires: moving
/// the number is a conscious decision shared with those files.
@Suite
struct TheTwelfthToolIsServedWithADeclaredSchemaJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private func station() throws -> [String: String] {
        let script = try stage.script("present", "exit 0")
        return try stage.configured(stage.backend("present", running: script))
    }

    private func toolList() throws -> [String: Any] {
        try ask([.initialize, .initialized, .request(id: 2, method: "tools/list")],
                environment: try station())[2] ?? [:]
    }

    private func handsAnswer(arguments: [String: Any]) throws -> [String: Any] {
        try ask([.initialize, .initialized,
                 .call(id: 2, "backend_prove", arguments)],
                environment: try station())[2] ?? [:]
    }
//: @use-case:hands.is_served_with_backend_required

    @Test func `serves thirteen tools, with hands and tags among them`() throws {
        #expect(canaryIsAbsent)
        let listed = try toolList()

        #expect(listed.toolNames.contains("backend_prove"), """
        a tool nobody lists is a tool no agent can find: \(listed.toolNames.sorted())
        """)
        #expect(listed.toolNames.contains("dispatch_tags"), """
        a tool nobody lists is a tool no agent can find: \(listed.toolNames.sorted())
        """)
        #expect(listed.toolNames.count == 13, """
        twelve tools shipped and tags is the thirteenth. The count is asserted so a tool \
        added or lost by accident is a failing test rather than a surprise: \
        \(listed.toolNames.sorted())
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `declares backend as required and closes the schema`() throws {
        // Deliberate departure from `capabilities` and `catalogue`: both leave
        // `backend` optional so a caller can ask about every row. Probing every
        // row for a written file is a fleet operation that spends real time and
        // real money, and ADR 016 clause 13 forbids fleet tools.
        #expect(canaryIsAbsent)
        let tool = try #require(try toolList().tool("backend_prove"),
                                "hands is not in the tool list at all")
        let schema = try #require(tool["inputSchema"] as? [String: Any],
                                  "a tool with no declared schema is one a client must guess at")
        let properties = schema["properties"] as? [String: Any] ?? [:]
        let required = schema["required"] as? [String] ?? []

        #expect(properties["backend"] != nil, """
        the one argument this tool reads is not declared: \(properties.keys.sorted())
        """)
        #expect(properties.keys.sorted() == ["backend"], """
        this tool reads `backend` and nothing else. A declared key it does not read is a \
        promise: \(properties.keys.sorted())
        """)
        #expect(required.contains("backend"), """
        `backend` is REQUIRED — probing every row is a fleet operation ADR 016 clause 13 \
        forbids: \(required)
        """)
        #expect(schema["additionalProperties"] as? Bool == false, """
        a key nobody declares is a key nobody reads: \(schema)
        """)
        #expect(canaryIsAbsent)
    }
//: @use-case:end hands.is_served_with_backend_required

//: @use-case:hands.missing_backend_is_refused
    @Test func `refuses a call with no backend rather than probing every row`() throws {
        // Without this, a missing name looks like "all rows" — the shape
        // capabilities and catalogue allow, and the shape this tool forbids.
        #expect(canaryIsAbsent)
        let answer = try handsAnswer(arguments: [:])

        #expect(answer.isError, """
        a call with no backend was accepted. Probing every configured row is a fleet \
        operation this tool must refuse: \(answer.text.prefix(400))
        """)
        // AND the refusal is about the argument. Without this the assertion
        // above is satisfied by any error at all — including "no such tool" —
        // and would have passed before this tool existed.
        #expect(answer.text.contains("backend"), """
        the refusal does not name the argument it needs: \(answer.text.prefix(400))
        """)
        #expect(!answer.text.contains("no such tool"), """
        the tool is not served at all; a missing-argument refusal is a different claim: \
        \(answer.text.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }
//: @use-case:end hands.missing_backend_is_refused

//: @use-case:hands.undeclared_argument_is_refused_by_name
    @Test(arguments: ["backends", "Backend", "cursor", "max_rows"])
    func `refuses a key it does not declare rather than passing over it`(stray: String) throws {
        // Including the near misses and keys a caller would most plausibly
        // borrow from `list` or `capabilities`. Accepting one and ignoring it
        // means a caller who asked about one backend never learns their key
        // was dropped.
        #expect(canaryIsAbsent)
        let answer = try handsAnswer(arguments: ["backend": "present", stray: "x"])

        #expect(answer.isError, """
        `\(stray)` was accepted and passed over. A caller who asked for a narrowing this tool \
        does not offer would never know: \(answer.text.prefix(400))
        """)
        #expect(answer.text.contains(stray), """
        the refusal does not name the key it did not read: \(answer.text.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }
//: @use-case:end hands.undeclared_argument_is_refused_by_name
}
