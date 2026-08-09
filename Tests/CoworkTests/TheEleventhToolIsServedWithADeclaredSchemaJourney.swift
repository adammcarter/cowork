import Foundation
import Testing

/// **v2 serves ten tools and must now serve eleven.** A tool nobody lists is a
/// tool no agent can find, and this one exists to be found by an agent choosing
/// what to dispatch to.
///
/// ```
///   backend               optional   narrow to one configured backend
///   required              []         a caller that has to CHOOSE calls this,
///                                    and holds no name yet
///   additionalProperties  false      a key nobody declares is refused BY NAME
/// ```
///
/// The schema half is the one that has bitten this build before. Every tool here
/// refuses an undeclared key rather than passing over it, for the reason ADR 016
/// clause 4 gives: a caller who asked for a narrowing cowork does not offer would
/// otherwise get the whole snapshot back and never know — and for this tool the
/// whole snapshot means contacting every configured endpoint.
///
/// **The tool count in `TheTenthToolIsServedWithADeclaredSchemaJourney` says
/// ten.** That is a deliberate assertion, so an eleventh tool makes it fail —
/// which is the assertion working. It belongs to a row that names ten and is not
/// this slice's to edit; the count moving is a decision, and it needs to be
/// taken where that row is.
@Suite
struct TheEleventhToolIsServedWithADeclaredSchemaJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private func station() throws -> [String: String] {
        try stage.catalogueConfigured(
            stage.providerRow("omlx", baseURL: "https://127.0.0.1:8062"))
    }

    private func toolList() throws -> [String: Any] {
        try ask([.initialize, .initialized, .request(id: 2, method: "tools/list")],
                environment: try station())[2] ?? [:]
    }

    @Test func `serves eleven tools, with catalogue among them`() throws {
        #expect(canaryIsAbsent)
        let listed = try toolList()

        #expect(listed.toolNames.contains("catalogue"), """
        a tool nobody lists is a tool no agent can find: \(listed.toolNames.sorted())
        """)
        #expect(listed.toolNames.count == 11, """
        ten tools shipped and this is the eleventh. The count is asserted so a tool added or \
        lost by accident is a failing test rather than a surprise: \(listed.toolNames.sorted())
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `declares backend as the one optional argument and closes the schema`() throws {
        #expect(canaryIsAbsent)
        let tool = try #require(try toolList().tool("catalogue"),
                                "catalogue is not in the tool list at all")
        let schema = try #require(tool["inputSchema"] as? [String: Any],
                                  "a tool with no declared schema is one a client must guess at")
        let properties = schema["properties"] as? [String: Any] ?? [:]

        #expect(properties["backend"] != nil, """
        the one narrowing this tool offers is not declared: \(properties.keys.sorted())
        """)
        #expect(properties.keys.sorted() == ["backend"], """
        this tool reads `backend` and nothing else. A declared key it does not read is a \
        promise: \(properties.keys.sorted())
        """)
        #expect(schema["required"] as? [String] == [], """
        nothing is required: a caller that has to choose a backend is exactly who calls this, \
        and they hold no name yet: \(schema["required"] ?? "absent")
        """)
        #expect(schema["additionalProperties"] as? Bool == false, """
        a key nobody declares is a key nobody reads: \(schema)
        """)
        #expect(canaryIsAbsent)
    }

    @Test(arguments: ["backends", "Backend", "cursor", "max_rows"])
    func `refuses a key it does not declare rather than passing over it`(stray: String) throws {
        // Including the near misses and the two keys a caller would most
        // plausibly borrow from `list`. Accepting one and ignoring it means a
        // caller who asked to narrow gets every configured endpoint contacted
        // instead, and is never told.
        #expect(canaryIsAbsent)
        let answer = try catalogueAnswer(from: try station(),
                                         arguments: [stray: "nvidia"])

        #expect(answer.isError, """
        `\(stray)` was accepted and passed over. A caller who asked for a narrowing this tool \
        does not offer would get the whole snapshot contacted and never know: \
        \(answer.raw.prefix(400))
        """)
        #expect(answer.raw.contains(stray), """
        the refusal does not name the key it did not read: \(answer.raw.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }

    @Test(arguments: ["a number", "a boolean", "a list"])
    func `refuses a backend that is not a string`(shape: String) throws {
        // The value is built here rather than passed in, because a JSON value
        // is not `Sendable` and a parameterised test cannot carry one. The
        // discriminator is the argument; the shape is what the tool sees.
        #expect(canaryIsAbsent)
        let value: Any
        switch shape {
        case "a number": value = 42
        case "a boolean": value = true
        default: value = ["nvidia"]
        }
        let answer = try catalogueAnswer(from: try station(), arguments: ["backend": value])

        #expect(answer.isError, """
        `backend` arrived as \(shape) and was accepted rather than refused: \
        \(answer.raw.prefix(400))
        """)
        // AND the refusal is about the argument. Without this the assertion
        // above is satisfied by any error at all — including "no such tool" —
        // and would have passed before this tool existed.
        #expect(answer.raw.contains("backend"), """
        the refusal does not name the argument it could not read, so a caller is told something \
        went wrong and not what to send instead: \(answer.raw.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }
}
