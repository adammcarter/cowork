//: @use-case:dispatch.enumeration.a_listing_must_say_which_scope_it_wants
import Foundation
import Testing

/// The journey for
/// `dispatch.enumeration.a_listing_must_say_which_scope_it_wants`.
///
/// `list` takes a REQUIRED `scope`, of exactly two words. `session` is the work
/// this cowork's own session started; `global` is every dispatch in the records
/// root, which is what `list` has always answered.
///
/// **Required, and that is the whole decision.** ADR 015 clause 7 chose a
/// DEFAULT of the current root with an explicit `scope=all` beside it, and three
/// design rounds narrowed `list` the same way before it was deliberately widened
/// again — because a scoped listing makes a dead cowork's records invisible to
/// its replacement, and that is the crash-recovery case the tool exists for. A
/// required argument settles both: nothing is hidden by a silent default,
/// because there is no default. A caller that wants everything says so.
///
/// The two claims that cannot be tested from inside one process are the ones
/// below that use two: a session is a LINEAGE root and not a process, so two
/// coworks sharing a session share its work; and a cowork serving a DIFFERENT
/// agent session sees its neighbour's work under `global` and not under
/// `session`.
///
/// **What a session means changed when the daemon landed.** It was once "this
/// server process", because a server WAS a session — so a replacement cowork
/// minted a root and could not see its predecessor's work at all. That is
/// backwards under a daemon, where the same user reconnects to a process that
/// never went away: a session is the AGENT session now, and its work survives
/// the cowork that happened to be serving it.
@Suite
struct AListingMustSayWhichScopeJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    private func stagedEnvironment() throws -> [String: String] {
        try stage.configured(
            stage.backend("scope_journey_talker",
                          running: try stage.script("talker", "printf 'SCOPE JOURNEY: spoke\\n'")))
    }

    /// The shipped refusal for a key `list` does not declare. Asserted ABSENT
    /// everywhere below: "scope is not an argument" and "`all` is not a scope"
    /// are different contracts, and only the second is this row.
    private let strayKeyRefusal = "is not an argument it declares"

    /// One `list` call, spelt by hand rather than through the page helpers,
    /// because the helpers now always send a scope and the first claim here is
    /// about a call that sends none.
    private func listing(_ arguments: [String: Any],
                         from environment: [String: String]) throws -> ListedPage {
        let replies = try ask([.initialize, .initialized, .call(id: 2, "dispatch_list", arguments)],
                              environment: environment)
        guard let reply = replies[2] else { return ListedPage(text: "", isError: true) }
        return ListedPage(reply)
    }

    // MARK: A call that names no scope

    @Test func `a list that names no scope is refused rather than defaulted`() throws {
        try plant(PlantedRecord(id: plantedIdentifier(1), task: "SCOPE JOURNEY: a planted record"),
                  under: records)

        let page = try listing([:], from: try stagedEnvironment())

        #expect(page.isError,
                """
                    a listing with no scope was answered. There is no default: a silent one \
                    would hide a dead cowork's records behind a word nobody typed, which is \
                    exactly the crash-recovery case: \(page.raw)
                    """)
        #expect(page.raw.hasPrefix("refused"),
                "a missing required argument is a refusal, never a fault: \(page.raw)")
        #expect(page.raw.contains("session") && page.raw.contains("global"),
                "the refusal names the two words a caller may say: \(page.raw)")
        #expect(page.rows.isEmpty, "a refusal returns no rows: \(page.raw)")
    }

    // MARK: A word outside the closed vocabulary

    /// `all` is first on purpose: it is the word ADR 015 clause 7 chose for the
    /// wide view, and this decision supersedes it. A build that quietly kept
    /// accepting it would leave two spellings of one scope alive.
    @Test(arguments: ["all", "Session", "GLOBAL", " global", "global ", "", "current", "mine"])
    func `a word outside the two is refused by name rather than guessed`(spelling: String) throws {
        try plant(PlantedRecord(id: plantedIdentifier(1), task: "SCOPE JOURNEY: a planted record"),
                  under: records)

        let page = try listing(["scope": spelling], from: try stagedEnvironment())

        #expect(page.isError,
                """
                    `\(spelling)` is not a scope, and answering it with a well-formed page \
                    would conceal the spelling — ADR 016 clause 4: \(page.raw)
                    """)
        #expect(page.raw.hasPrefix("refused"),
                "a bad value is a refusal, never a fault: \(page.raw)")
        #expect(!page.raw.contains(strayKeyRefusal),
                """
                    `scope` is a DECLARED argument whose value is outside the closed \
                    vocabulary; the stray-key refusal is the wrong contract: \(page.raw)
                    """)
        #expect(page.rows.isEmpty, "a refusal returns no rows: \(page.raw)")
    }

    /// The shapes a caller can put on the wire that are not a word. Written as
    /// one test rather than parameterised because the values are heterogeneous
    /// JSON and an `Any` argument is not something a parameterised case can
    /// carry.
    @Test func `a scope that is not a word at all is refused for its shape`() throws {
        let environment = try stagedEnvironment()
        let shapes: [(name: String, value: Any)] = [
            ("an integer", 1), ("a boolean", true), ("null", NSNull()),
            ("an array of the right word", ["session"]),
        ]

        for shape in shapes {
            let page = try listing(["scope": shape.value], from: environment)

            #expect(page.isError,
                    "\(shape.name) is not one of the two words: \(page.raw)")
            #expect(page.raw.hasPrefix("refused"),
                    "a bad shape is a refusal, never a fault (\(shape.name)): \(page.raw)")
            #expect(!page.raw.contains(strayKeyRefusal),
                    """
                        the refusal is about the VALUE's shape, not about the key \
                        (\(shape.name)): \(page.raw)
                        """)
            #expect(page.rows.isEmpty, "a refusal returns no rows (\(shape.name)): \(page.raw)")
        }
    }

    // MARK: What each word answers

    @Test func `session is the work this cowork's own session started`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let environment = try stagedEnvironment()

        // One process throughout: it dispatches, and then asks about its own
        // session. Nothing here needs a second cowork, because the claim is
        // about the work this one started.
        let ran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "SCOPE JOURNEY: say something inert",
                          "backend": "scope_journey_talker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
            { _ in .call(id: 4, "dispatch_list", ["scope": "session"]) },
        ], environment: environment)
        let id = identifier(ran[2])

        let page = ListedPage(try #require(ran[4], "the session listing returned nothing"))

        #expect(!page.isError, "a session listing was refused: \(page.raw)")
        #expect(page.row(id) != nil,
                "a cowork could not see the work it started itself: \(page.raw)")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    /// **A DEAD COWORK'S WORK STAYS WITH ITS SESSION, and is another session's
    /// only under `global`.**
    ///
    /// This row used to say a replacement cowork could not see its predecessor's
    /// work under `session` at all, and that was true for as long as a cowork
    /// server WAS a session: a replacement minted a root of its own, so its
    /// predecessor's work belonged to somebody else. Under a daemon that is
    /// backwards — the same user, in the same terminal, after a `/mcp
    /// reconnect` or a crash, is the SAME session, and being told none of their
    /// own work exists is what this change exists to stop.
    ///
    /// So the claim is inverted on the half that changed and kept on the half
    /// that did not, which is a stronger property than the one it replaces:
    ///
    /// ```
    ///   the same agent session    sees its predecessor's work under `session`
    ///   a different agent session does not, and finds it under `global`
    /// ```
    ///
    /// The second half is why `global` exists, and it is unchanged.
    @Test func `a dead cowork's work stays with its session and is found by global`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        var environment = try stagedEnvironment()
        // NAMED rather than inherited from whoever is running the suite, so
        // "the same session" and "a different session" below are facts this
        // test set rather than accidents of the runner's environment.
        environment["COWORK_ROOT_ID"] = nil
        environment["CLAUDE_CODE_SESSION_ID"] = "5c0ced31-0000-4000-8000-00000000dead"

        // One process, which ends when `converse` finishes with it. It derives
        // its root from the agent session above, exactly as a cowork started by
        // a host session that set no `COWORK_ROOT_ID` does.
        let ran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "SCOPE JOURNEY: work its starter will not outlive",
                          "backend": "scope_journey_talker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        let id = identifier(ran[2])
        #expect(try #require(ran[3]).text.contains("state: succeeded"),
                "the first process really did record an ending, so there is something to find")

        // A REPLACEMENT COWORK FOR THE SAME AGENT SESSION — the crash-recovery
        // and reconnect arrangement. Same user, same terminal, new process.
        let mine = try listing(["scope": "session"], from: environment)

        // AND A GENUINELY DIFFERENT SESSION, over the same records root.
        var stranger = environment
        stranger["CLAUDE_CODE_SESSION_ID"] = "00000000-0000-4000-8000-0000000ffffe"
        let theirs = try listing(["scope": "session"], from: stranger)
        let everything = try listing(["scope": "global"], from: stranger)

        #expect(!mine.isError, "the session listing was refused: \(mine.raw)")
        #expect(mine.row(id) != nil,
                """
                    a session was told none of its own work existed after the cowork serving it \
                    died. That is what a `/mcp reconnect` looks like, and it is the whole reason \
                    this behaviour changed: \(mine.raw)
                    """)
        #expect(theirs.row(id) == nil,
                """
                    a different agent session claimed somebody else's work as its own, so \
                    `scope: session` has stopped separating anybody: \(theirs.raw)
                    """)
        #expect(everything.row(id) != nil,
                """
                    a stranger could not see another session's work under `global`, which is the \
                    only reason this tool exists: \(everything.raw)
                    """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `a session is a lineage root and not a process`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        var environment = try stagedEnvironment()
        // The value a host session hands every cowork it starts (ADR 015
        // clause 3). Two processes carrying it are one session, and that is the
        // difference between scoping by lineage and scoping by process.
        environment["COWORK_ROOT_ID"] = "s_11111111-2222-4333-8444-555555555555"

        let ran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "SCOPE JOURNEY: work a sibling cowork shares",
                          "backend": "scope_journey_talker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        let id = identifier(ran[2])

        // A second process, under the same host session, which never saw the
        // first.
        let sibling = try listing(["scope": "session"], from: environment)

        #expect(!sibling.isError, "the session listing was refused: \(sibling.raw)")
        #expect(sibling.row(id) != nil,
                """
                    two coworks under one host session are one session, and the second could \
                    not see the first's work: \(sibling.raw)
                    """)

        // And a third whose host session is a different one, so the same record
        // is somebody else's work.
        var elsewhere = environment
        elsewhere["COWORK_ROOT_ID"] = "s_99999999-8888-4777-8666-555555555555"
        let stranger = try listing(["scope": "session"], from: elsewhere)

        #expect(stranger.row(id) == nil,
                "another host session's work was claimed as this one's: \(stranger.raw)")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    // MARK: What cowork has not established

    @Test func `a record carrying no lineage is neither claimed by a session nor hidden from one`()
        throws
    {
        // A record from before lineage was recorded. Its session is not
        // established, so a session listing may neither drop it — which states
        // it is somebody else's — nor return it plainly, which states it is
        // yours (ADR 001 clause 7).
        try plant(PlantedRecord(id: plantedIdentifier(1),
                                task: "SCOPE JOURNEY: a record nobody attributed"),
                  under: records)

        let page = try listing(["scope": "session"], from: try stagedEnvironment())

        #expect(!page.isError, "the session listing was refused: \(page.raw)")
        let row = try #require(page.row(plantedIdentifier(1)),
                               "an unattributed record was dropped from a session: \(page.raw)")
        #expect(row["filter-membership"] == "unknown",
                "an unattributed record was returned as an established match: \(page.raw)")
        #expect(row["filter-unknown-fields"] == "scope",
                "the unanswered predicate is named, and it is the one that was asked: \(page.raw)")
    }

    @Test func `global answers exactly what list has always answered`() throws {
        for rank in 1...3 {
            try plant(PlantedRecord(id: plantedIdentifier(rank),
                                    task: "SCOPE JOURNEY: planted \(rank)"),
                      under: records)
        }

        let page = try listing(["scope": "global"], from: try stagedEnvironment())

        #expect(!page.isError, "a global listing was refused: \(page.raw)")
        #expect(page.identifiers == (1...3).map { plantedIdentifier($0) },
                "global is the whole root, in the shipped order: \(page.raw)")
        #expect(page.advanced == nil,
                """
                    `global` is the shipped unfiltered listing and carries no progress line; \
                    an existing consumer has nothing new to trip on: \(page.raw)
                    """)
        #expect(!page.raw.contains("filter-membership"),
                "an unfiltered page carries no filtering vocabulary: \(page.raw)")
    }

    // MARK: The schema a calling model reads

    @Test func `the schema declares scope, requires it, and closes its vocabulary`() throws {
        let replies = try ask([.initialize, .initialized,
                               .request(id: 2, method: "tools/list")],
                              environment: try stagedEnvironment())
        let tools = try #require(replies[2])
        let list = try #require(tools.tool("dispatch_list"), "no `list` tool in the listing")
        let schema = try #require(list["inputSchema"] as? [String: Any])
        let properties = try #require(schema["properties"] as? [String: Any])

        let scope = try #require(properties["scope"] as? [String: Any],
                                 "`scope` is not declared, so no caller can discover it")
        #expect(scope["type"] as? String == "string")
        #expect((scope["enum"] as? [String])?.sorted() == ["global", "session"],
                """
                    the vocabulary is closed in the schema, so a calling model reads the two \
                    words rather than guessing one: \(scope)
                    """)
        #expect(schema["required"] as? [String] == ["scope"],
                """
                    `scope` is REQUIRED. A caller that says nothing must be refused rather \
                    than given a view nobody chose: \(schema)
                    """)
    }
}
//: @use-case:end dispatch.enumeration.a_listing_must_say_which_scope_it_wants
