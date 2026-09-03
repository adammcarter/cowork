import Foundation
import Testing

/// THE TOOL LIST AS THE ONLY THING AN AGENT HAS.
///
/// A client hands a model `tools/list` and nothing else. Every question it can
/// answer without a round trip — which tool starts work, which one only looks,
/// where a model name goes — it answers from these thirteen names and their
/// prose, or it asks a person.
///
/// Measured 2026-09-02: an agent that needed to name a model read
/// `capabilities`, read `catalogue`, sent a `model` argument, was refused for an
/// undeclared key, and asked a person. Three tools were in front of it and none
/// of their names said which one answered its question, because they were three
/// bare words out of thirteen bare words. This suite is what the list has to
/// keep being true afterwards.
///
/// ```
///   dispatch_*   one piece of work: start, steer, watch, read back
///   backend_*    what can do the work: which rows, which models, which prove out
/// ```
///
/// **The table below IS the contract, written out rather than read from the
/// build.** A suite that asked the binary what it serves and then checked the
/// binary against its own answer would pass for any list at all.
@Suite
struct AnAgentCanTellTheToolsApartFromTheirNamesJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// The thirteen, and the family each belongs to.
    private static let work = ["dispatch_start", "dispatch_resume", "dispatch_reply",
                               "dispatch_finish", "dispatch_cancel", "dispatch_status",
                               "dispatch_wait", "dispatch_output", "dispatch_list",
                               "dispatch_tags"]
    private static let backends = ["backend_list", "backend_models", "backend_prove"]
    private static var served: Set<String> { Set(work + backends) }

    /// Every spelling this build retired, and what replaced it.
    ///
    /// `follow_up` and `send` are in here with the twelve. ADR 031 clause 4
    /// removed them and left a caller reading `no such tool`, which is true and
    /// no help; they are answered now for the same reason the rest are.
    private static let retired: [(old: String, now: String)] = [
        ("dispatch", "dispatch_start"),
        ("resume", "dispatch_resume"),
        ("follow_up", "dispatch_resume"),
        ("reply", "dispatch_reply"),
        ("send", "dispatch_reply"),
        ("finish", "dispatch_finish"),
        ("cancel", "dispatch_cancel"),
        ("status", "dispatch_status"),
        ("wait", "dispatch_wait"),
        ("output", "dispatch_output"),
        ("list", "dispatch_list"),
        ("tags", "dispatch_tags"),
        ("capabilities", "backend_list"),
        ("catalogue", "backend_models"),
        ("hands", "backend_prove"),
    ]

    private func station() throws -> [String: String] {
        let script = try stage.script("present", "exit 0")
        return try stage.configured(stage.backend("present", running: script))
    }

    private func toolList() throws -> [String: Any] {
        try ask([.initialize, .initialized, .request(id: 2, method: "tools/list")],
                environment: try station())[2] ?? [:]
    }

    // MARK: The names

    @Test func `serves exactly the thirteen family names and no bare word`() throws {
        #expect(canaryIsAbsent)
        let listed = Set(try toolList().toolNames)

        #expect(listed == Self.served, """
        Served and not named here: \(listed.subtracting(Self.served).sorted()). \
        Named here and not served: \(Self.served.subtracting(listed).sorted()).
        """)
        #expect(listed.allSatisfy { $0.hasPrefix("dispatch_") || $0.hasPrefix("backend_") }, """
        every core tool carries its family, so a caller scanning a list sees two jobs \
        rather than thirteen unrelated words: \(listed.sorted())
        """)
        #expect(canaryIsAbsent)
    }

    // MARK: Nothing points anywhere that is not there

    /// EVERY TOOL THIS LIST TELLS A CALLER TO CALL NEXT IS A TOOL IT SERVES.
    ///
    /// The assertion that rots. It passes the day the prose is written, and the
    /// day after a tool is renamed, split or dropped it is the only thing in the
    /// suite that fails — every other test goes on passing while `dispatch_wait`
    /// in somebody's description quietly stops resolving.
    @Test func `every tool a description names is a tool this build serves`() throws {
        #expect(canaryIsAbsent)
        let listed = try toolList()
        var dangling: [String: [String]] = [:]

        for name in listed.toolNames {
            let named = Self.backtickedNames(in: Self.prose(of: listed.tool(name) ?? [:]))
            let missing = named.filter { $0.hasPrefix("dispatch_") || $0.hasPrefix("backend_") }
                .filter { !Self.served.contains($0) }
            if !missing.isEmpty { dangling[name] = missing.sorted() }
        }

        #expect(dangling.isEmpty, """
        a description sending a caller to a tool nobody serves is worse than one saying \
        nothing: the caller spends a round trip finding out. \(dangling)
        """)
        #expect(canaryIsAbsent)
    }

    /// AND NO DESCRIPTION STILL CARRIES A NAME THIS BUILD RETIRED.
    ///
    /// The other half, and the one a rename actually breaks: prose that goes on
    /// saying "read it with `status`" after `status` became `dispatch_status`
    /// costs a caller the same round trip, and nothing else notices.
    ///
    /// A record FIELD that shares a retired tool's spelling is written with its
    /// colon — `resume:`, `hands:` — which is how the answers print it anyway.
    @Test func `no description still names a tool this build retired`() throws {
        #expect(canaryIsAbsent)
        let listed = try toolList()
        let gone = Set(Self.retired.map(\.old))
        var stale: [String: [String]] = [:]

        for name in listed.toolNames {
            let named = Self.backtickedNames(in: Self.prose(of: listed.tool(name) ?? [:]))
            let old = named.filter(gone.contains)
            if !old.isEmpty { stale[name] = old.sorted() }
        }

        #expect(stale.isEmpty, """
        these descriptions name tools that no longer exist. Spell a record field with its \
        colon so it is not read as a call: \(stale)
        """)
        #expect(canaryIsAbsent)
    }

    // MARK: The three tools that answer "what can I do"

    /// Each of the three says what the other two do, because an agent that has
    /// to read all three to find out which one answers its question is exactly
    /// the failure this rename was for.
    @Test(arguments: ["backend_list", "backend_models", "backend_prove"])
    func `each backend tool names its two siblings and what they do instead`(
        _ name: String
    ) throws {
        #expect(canaryIsAbsent)
        let tool = try #require(try toolList().tool(name), "\(name) is not served at all")
        let description = tool["description"] as? String ?? ""

        for sibling in Self.backends where sibling != name {
            #expect(description.contains(sibling), """
            `\(name)` does not mention `\(sibling)`, so a caller holding one of the three \
            has no way to tell from it whether the other answers its question: \(description)
            """)
        }
        #expect(canaryIsAbsent)
    }

    // MARK: Where a model goes, and where an effort goes

    /// The measured failure, pinned. An agent holding only this list must be
    /// able to work out how to name a model without asking anyone.
    @Test func `dispatch_start says the model rides in the backend id`() throws {
        #expect(canaryIsAbsent)
        let tool = try #require(try toolList().tool("dispatch_start"),
                                "dispatch_start is not served at all")
        let schema = try #require(tool["inputSchema"] as? [String: Any])
        let properties = schema["properties"] as? [String: Any] ?? [:]
        let backend = (properties["backend"] as? [String: Any])?["description"] as? String ?? ""

        #expect(backend.contains("row/model"), """
        the shape of a backend id that carries a model is the fact an agent could not \
        find: \(backend)
        """)
        #expect(backend.contains("backend_models"), """
        and it has to say which tool prints the model half exactly: \(backend)
        """)
        #expect(properties["model"] == nil, """
        there is no `model` argument, and declaring one would be the other way to fix this — \
        this suite pins the way that was chosen: \(properties.keys.sorted())
        """)
        #expect(properties["effort"] != nil, """
        `effort` is its own argument and a caller reads that from the schema: \
        \(properties.keys.sorted())
        """)
        let effort = (properties["effort"] as? [String: Any])?["description"] as? String ?? ""
        #expect(effort.contains("effort_args"), """
        and the effort prose says what happens against a row that takes none, because no \
        tool can list the accepted words: \(effort)
        """)
        #expect(canaryIsAbsent)
    }

    /// And a caller that reaches for `model` anyway is told where it goes,
    /// rather than being handed the list of arguments that does not contain it.
    @Test func `a model argument is refused by naming where a model belongs`() throws {
        #expect(canaryIsAbsent)
        let refused = try ask([.initialize, .initialized,
                               .call(id: 2, "dispatch_start",
                                     ["task": "work", "backend": "present",
                                      "intent": "Prove the model refusal",
                                      "workspace": NSNull(), "model": "sonnet"])],
                              environment: try station())[2] ?? [:]

        #expect(refused.isError, "a key nobody declares is refused: \(refused.text)")
        #expect(refused.text.contains("dispatch.model_is_part_of_the_backend"), """
        named, so a client can branch on it without reading English: \(refused.text)
        """)
        #expect(refused.text.contains("present/sonnet"), """
        and it spells the id the caller should have sent, out of the two halves it already \
        holds — a refusal that only says "put it in `backend`" leaves the same guess: \
        \(refused.text)
        """)
        #expect(refused.text.contains("backend_models"), """
        and names the tool that prints model ids exactly: \(refused.text)
        """)
        #expect(canaryIsAbsent)
    }

    // MARK: The old names

    /// REMOVED, NOT ALIASED — and the refusal names the replacement exactly.
    ///
    /// Both halves matter and they pull against each other. A build that
    /// answered `dispatch` would teach callers that either spelling is correct
    /// (ADR 031 clause 4). A build that answered `no such tool` would be true
    /// and useless: the caller has to go back to `tools/list` and work out which
    /// of thirteen words replaced its one.
    @Test(arguments: AnAgentCanTellTheToolsApartFromTheirNamesJourney.retired)
    func `a retired name is refused, naming the tool that replaced it`(
        _ pair: (old: String, now: String)
    ) throws {
        #expect(canaryIsAbsent)
        let answer = try ask([.initialize, .initialized, .call(id: 2, pair.old, [:])],
                             environment: try station())[2] ?? [:]

        #expect(answer.isError, """
        `\(pair.old)` still answers. A surface serving both spellings teaches callers that \
        either is correct: \(answer.text)
        """)
        #expect(answer.text.contains(pair.now), """
        and the refusal has to name `\(pair.now)` exactly — a caller that has to guess which \
        word replaced `\(pair.old)` spends the round trip the rename was meant to save: \
        \(answer.text)
        """)
        #expect(!(try toolList().toolNames.contains(pair.old)), """
        and it is gone from the list as well as from the switch: \(pair.old)
        """)
        #expect(canaryIsAbsent)
    }

    /// A name that never named a cowork tool still gets the ordinary answer.
    /// The forwarding above is a fact about names this build retired, not a
    /// habit of guessing at what a caller meant.
    @Test(arguments: ["telepathy", "dispatch_", "backend_everything", "role_absent"])
    func `a name nobody ever served is refused as unknown and nothing else`(
        _ name: String
    ) throws {
        #expect(canaryIsAbsent)
        let answer = try ask([.initialize, .initialized, .call(id: 2, name, [:])],
                             environment: try station())[2] ?? [:]

        #expect(answer.isError)
        #expect(answer.text.contains("no such tool: \(name)"), """
        cowork does not invent a replacement for a word it has never served: \(answer.text)
        """)
        #expect(canaryIsAbsent)
    }

    // MARK: Reading the prose

    /// A tool's own description and every argument description it declares.
    private static func prose(of tool: [String: Any]) -> String {
        var pieces = [tool["description"] as? String ?? ""]
        let schema = tool["inputSchema"] as? [String: Any] ?? [:]
        for (_, property) in schema["properties"] as? [String: Any] ?? [:] {
            pieces.append((property as? [String: Any])?["description"] as? String ?? "")
        }
        return pieces.joined(separator: "\n")
    }

    /// Every `` `token` `` in a piece of prose, which is how this file's own
    /// convention marks a name a caller can type.
    private static func backtickedNames(in prose: String) -> [String] {
        prose.split(separator: "`", omittingEmptySubsequences: false)
            .enumerated()
            .filter { $0.offset % 2 == 1 }
            .map { String($0.element) }
    }
}
