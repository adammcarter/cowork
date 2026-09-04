import Foundation
import Testing

/// **The last missing feature of v1, driven end to end against the real
/// binary** (ADR 013, and ADR 016 clause 1's "plus zero or more role tools").
///
/// ```
///   <config dir>/roles/review.role
///        │  read ONCE, before a single tool is served
///        ▼
///   tools/list   twelve core tools + role_review          ADDITIVE
///        │
///   role_review(brief:…, target:…, backend:…, workspace:…)
///        │  substituted, never paraphrased
///        ▼
///   ONE ordinary dispatch · id · origin · digest · the EXACT task sent
/// ```
///
/// A unit test cannot see a wire that is not there, and roles are almost
/// entirely wire: a parser that composes a perfect task is worth nothing if the
/// composition root never reads the directory, never advertises the tool, or
/// dispatches something other than what it showed the caller. So the arm that
/// matters most reads the task back OFF THE WORKER — the file a real process
/// wrote, in a real dispatch, started through the real tool.
@Suite
struct ARoleIsServedAsItsOwnToolJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// A role file in the directory beside the configuration — which is where
    /// cowork looks, and the reason this journey can see the wiring at all.
    private func role(_ file: String, _ text: String) throws {
        let directory = URL(fileURLWithPath: stage.path("roles"))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try text.write(to: directory.appendingPathComponent(file), atomically: true,
                       encoding: .utf8)
    }

    private static let review = """
    name = "review"
    description = "Review a target against a shared brief."

    [[slot]]
    name = "brief"
    description = "The shared brief every reviewer gets."

    [[slot]]
    name = "target"
    description = "What to review."
    required = false
    ---
    You are reviewing.

    Brief:
    {brief}

    Target:
    {target}
    """

    /// A worker that writes down the task it was handed. The whole point of the
    /// golden arm: what cowork SHOWED the caller and what the worker RECEIVED
    /// are two different claims, and only one of them can be checked by reading
    /// a reply.
    private func station() throws -> (environment: [String: String], received: String) {
        let received = stage.path("received-task")
        let script = try stage.script("worker", "printf '%s' \"$1\" > \(received)")
        return (try stage.configured(stage.backend("worker", running: script)), received)
    }

    private func toolList(_ environment: [String: String]) throws -> [String: Any] {
        try ask([.initialize, .initialized, .request(id: 2, method: "tools/list")],
                environment: environment)[2] ?? [:]
    }

    /// The thirteen this build serves, named here so "additive" is checked
    /// against a list rather than against a number that could move for any
    /// reason at all.
    private static let core = ["backend_list", "backend_models", "backend_prove",
                               "dispatch_cancel", "dispatch_finish", "dispatch_list",
                               "dispatch_output", "dispatch_reply", "dispatch_resume",
                               "dispatch_start", "dispatch_status", "dispatch_tags",
                               "dispatch_wait"]

    // MARK: The tool exists, and it is additive

//: @use-case:roles.a_role_is_served_as_its_own_additive_tool
    @Test func `serves a role as its own tool, on top of the core contract`() throws {
        #expect(canaryIsAbsent)
        try role("review.role", Self.review)
        let listed = try toolList(try station().environment)

        #expect(listed.toolNames.contains("role_review"), """
        the role file was read by nobody: \(listed.toolNames.sorted())
        """)
        #expect(Set(Self.core).isSubset(of: Set(listed.toolNames)), """
        a role removed or reshaped a core tool, which ADR 013 clause 2 forbids: \
        \(listed.toolNames.sorted())
        """)
        #expect(listed.toolNames.count == 14, """
        thirteen core tools and one role: \(listed.toolNames.sorted())
        """)
        #expect(canaryIsAbsent)
    }
//: @use-case:end roles.a_role_is_served_as_its_own_additive_tool

    /// ADR 016's own confirmation clause, and ADR 013 clause 2's: "deleting
    /// every role leaves exactly these core tools". Asserted by having no role
    /// directory at all, which is what every user starts with.
//: @use-case:roles.deleting_every_role_leaves_the_core_contract
    @Test func `leaves exactly the core tools when there are no roles at all`() throws {
        #expect(canaryIsAbsent)
        let listed = try toolList(try station().environment)

        #expect(listed.toolNames.sorted() == Self.core, """
        the core contract is not what it was with no roles present: \(listed.toolNames.sorted())
        """)
        #expect(canaryIsAbsent)
    }
//: @use-case:end roles.deleting_every_role_leaves_the_core_contract

//: @use-case:roles.the_tool_declares_its_slots_beside_the_dispatch_choices
    @Test func `declares its slots beside the dispatch choices, and closes the schema`() throws {
        #expect(canaryIsAbsent)
        try role("review.role", Self.review)
        let tool = try #require(try toolList(try station().environment).tool("role_review"))
        let schema = try #require(tool["inputSchema"] as? [String: Any])
        let properties = schema["properties"] as? [String: Any] ?? [:]
        let required = schema["required"] as? [String] ?? []

        #expect(properties.keys.sorted()
            == ["backend", "brief", "effort", "intent", "interactive", "standing", "tags", "target",
                "teardown", "tool_servers", "workspace"],
            """
            the declared slots and the dispatch choices, and nothing else: \
            \(properties.keys.sorted())
            """)
        #expect(required.sorted() == ["backend", "brief", "intent", "workspace"], """
        a required slot and both dispatch choices are required; an optional slot is not: \
        \(required.sorted())
        """)
        #expect(schema["additionalProperties"] as? Bool == false, """
        a key nobody declares is a key nobody reads — and clause 4 refuses a catch-all: \(schema)
        """)
        #expect(canaryIsAbsent)
    }
//: @use-case:end roles.the_tool_declares_its_slots_beside_the_dispatch_choices

    /// Clause 8: the origin appears in the description, so a caller can tell a
    /// template their user installed from one that arrived with a repository
    /// BEFORE they invoke it.
//: @use-case:roles.the_description_names_the_roles_origin
    @Test func `names the role's origin and its digest in the description`() throws {
        #expect(canaryIsAbsent)
        try role("review.role", Self.review)
        let tool = try #require(try toolList(try station().environment).tool("role_review"))
        let described = tool["description"] as? String ?? ""

        #expect(described.contains("Review a target against a shared brief."), """
        the author's own description did not reach the tool list: \(described)
        """)
        #expect(described.contains("global"), "the origin is not disclosed: \(described)")
        #expect(described.contains("sha256:"), "the digest is not disclosed: \(described)")
        #expect(canaryIsAbsent)
    }
//: @use-case:end roles.the_description_names_the_roles_origin

    // MARK: The golden arm — what the WORKER received

//: @use-case:roles.a_role_composes_one_dispatch_and_shows_the_task_it_sent
    @Test func `composes the task, starts one dispatch, and sends exactly what it showed`()
        throws {
        #expect(canaryIsAbsent)
        try role("review.role", Self.review)
        let (environment, received) = try station()

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "role_review",
                         ["intent": "a journey dispatch", "brief": "be exact", "target": "the parser",
                          "backend": "worker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            // `scope` is required now, so this names `global` rather than
            // nothing. The question this journey asks is "did the role expand
            // to exactly one dispatch", and that answer must not depend on
            // which cowork happened to start it.
            { _ in .call(id: 4, "dispatch_list", ["scope": "global"]) },
        ], environment: environment)

        let accepted = try #require(replies[2])
        #expect(!accepted.isError, "the role tool refused its own invocation: \(accepted.text)")

        // What cowork SAID it composed.
        let shown = accepted.text.components(separatedBy: "--- task ---\n").last ?? ""
        #expect(shown == """
        You are reviewing.

        Brief:
        be exact

        Target:
        the parser
        """, "the rendered task is not the template with the values in it: \(shown)")

        // The three facts clause 6 requires beside the identifier.
        #expect(fact("role", in: accepted.text) == "review", "\(accepted.text)")
        #expect(fact("role-origin", in: accepted.text) == "global", "\(accepted.text)")
        #expect(fact("role-digest", in: accepted.text)?.hasPrefix("sha256:") == true,
                "\(accepted.text)")

        // WHAT THE WORKER GOT. The claim no reply can make about itself.
        let handed = try String(contentsOfFile: received, encoding: .utf8)
        #expect(handed == shown, """
        cowork showed the caller one task and handed the worker another:
        shown:  \(shown)
        handed: \(handed)
        """)

        // Clause 9: ONE dispatch, never two.
        let listed = try #require(replies[4]).text
        #expect(listed.split(separator: "\n").filter { $0.hasPrefix("id: ") }.count == 1, """
        a role expands to exactly one dispatch: \(listed)
        """)

        // Clause 6 again, from the RECORD rather than from the reply: a settled
        // dispatch can say which template produced it.
        let ended = try #require(replies[3]).text
        #expect(fact("role", in: ended) == "review", "\(ended)")
        #expect(fact("role-digest", in: ended) == fact("role-digest", in: accepted.text), """
        the digest the record kept is not the one the caller was told: \(ended)
        """)
        #expect(canaryIsAbsent)
    }
//: @use-case:end roles.a_role_composes_one_dispatch_and_shows_the_task_it_sent

    /// An optional slot nobody filled renders as nothing, and the dispatch
    /// still happens — the template's author wrote the surrounding prose
    /// knowing the value might be absent.
//: @use-case:roles.an_optional_slot_nobody_filled_renders_as_nothing
    @Test func `dispatches with an optional slot left unfilled`() throws {
        #expect(canaryIsAbsent)
        try role("review.role", Self.review)
        let (environment, received) = try station()

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "role_review",
                         ["intent": "a journey dispatch", "brief": "be exact", "backend": "worker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
        ], environment: environment)

        let accepted = try #require(replies[2])
        #expect(!accepted.isError, "\(accepted.text)")
        let handed = try String(contentsOfFile: received, encoding: .utf8)
        #expect(handed.hasSuffix("Target:\n"), """
        an unfilled optional slot became something other than nothing: \(handed)
        """)
        #expect(canaryIsAbsent)
    }
//: @use-case:end roles.an_optional_slot_nobody_filled_renders_as_nothing

    // MARK: What a role tool refuses

//: @use-case:roles.an_undeclared_argument_is_refused_by_name
    @Test(arguments: ["extra_instructions", "Brief", "task", "notes"])
    func `refuses an argument it does not declare, by name`(stray: String) throws {
        #expect(canaryIsAbsent)
        try role("review.role", Self.review)
        let answer = try ask([.initialize, .initialized,
                              .call(id: 2, "role_review",
                                    ["intent": "a journey dispatch", "brief": "b", "backend": "worker",
                                     "workspace": NSNull(), stray: "x"])],
                             environment: try station().environment)[2] ?? [:]

        #expect(answer.isError, """
        `\(stray)` was accepted. A role's slots are closed, and a catch-all extra-instructions \
        field is exactly what clause 4 refuses: \(answer.text.prefix(400))
        """)
        #expect(answer.text.contains(stray), """
        the refusal does not name the key it did not read: \(answer.text.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }
//: @use-case:end roles.an_undeclared_argument_is_refused_by_name

//: @use-case:roles.a_required_slot_nobody_filled_is_refused
    @Test func `refuses an invocation that leaves a required slot empty`() throws {
        #expect(canaryIsAbsent)
        try role("review.role", Self.review)
        let answer = try ask([.initialize, .initialized,
                              .call(id: 2, "role_review",
                                    ["intent": "a journey dispatch", "target": "t", "backend": "worker",
                                     "workspace": NSNull()])],
                             environment: try station().environment)[2] ?? [:]

        #expect(answer.isError, """
        a template with a hole where the brief should be was dispatched: \(answer.text.prefix(400))
        """)
        #expect(answer.text.contains("brief"), """
        the refusal does not name the slot it needed: \(answer.text.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }
//: @use-case:end roles.a_required_slot_nobody_filled_is_refused

//: @use-case:roles.a_role_never_chooses_the_backend
    @Test func `refuses a role call that names no backend, rather than choosing one`() throws {
        #expect(canaryIsAbsent)
        try role("review.role", Self.review)
        let answer = try ask([.initialize, .initialized,
                              .call(id: 2, "role_review",
                                    ["intent": "a journey dispatch", "brief": "b", "workspace": NSNull()])],
                             environment: try station().environment)[2] ?? [:]

        #expect(answer.isError, """
        a role chose a worker, which is the one thing clause 3 says it never does: \
        \(answer.text.prefix(400))
        """)
        #expect(answer.text.contains("backend"), "\(answer.text.prefix(400))")
        #expect(canaryIsAbsent)
    }
//: @use-case:end roles.a_role_never_chooses_the_backend

    // MARK: Failing closed, on the wire

    /// Clause 10 from outside: a role cowork cannot fully validate is not
    /// exposed at all, one bad file does not cost the user the others, and
    /// nothing about the core contract moves.
//: @use-case:roles.a_role_that_cannot_be_validated_is_not_served
    @Test func `serves no tool for a role it could not validate, and keeps the rest`() throws {
        #expect(canaryIsAbsent)
        try role("review.role", Self.review)
        try role("broken.role", """
        name = "broken"
        description = "Names a backend, which a role may never do."
        backend = "worker"
        ---
        do something
        """)
        let listed = try toolList(try station().environment)

        #expect(!listed.toolNames.contains("role_broken"), """
        a role that names a backend was served: \(listed.toolNames.sorted())
        """)
        #expect(listed.toolNames.contains("role_review"), """
        one broken file cost the user a role that was fine: \(listed.toolNames.sorted())
        """)
        #expect(Set(Self.core).isSubset(of: Set(listed.toolNames)), """
        a broken role disturbed the core contract: \(listed.toolNames.sorted())
        """)
        #expect(canaryIsAbsent)
    }
//: @use-case:end roles.a_role_that_cannot_be_validated_is_not_served

    /// And it SAYS SO. A role silently dropped is a tool the caller cannot
    /// find, with nothing anywhere saying it was ever meant to be there — the
    /// same failure as an unreadable record passed over. Stderr is the only
    /// stream a stdio server has that is not the protocol, so it is where the
    /// complaint goes and where this reads it back.
//: @use-case:roles.a_role_that_is_not_served_is_named_on_the_way_up
    @Test func `names the role it would not serve, on the way up`() throws {
        #expect(canaryIsAbsent)
        try role("broken.role", """
        name = "broken"
        description = "Names a backend, which a role may never do."
        backend = "worker"
        ---
        do something
        """)

        let outcome = try conversing(in: stage.path("."), [
            { _ in .initialize },
            { _ in .initialized },
            { _ in .request(id: 2, method: "tools/list") },
        ], environment: try station().environment)

        #expect(outcome.standardError.contains("broken.role"), """
        a broken role was dropped in silence: \(outcome.standardError)
        """)
        #expect(outcome.standardError.contains("role.unknown-key"), """
        the complaint does not carry cowork's own word for the fault: \(outcome.standardError)
        """)
        // And it did not refuse to serve: one bad template must not cost a user
        // every backend they have.
        #expect(outcome.replies[2]?.toolNames.contains("dispatch_start") == true, """
        a broken role stopped the server: \(outcome.replies[2]?.toolNames.sorted() ?? [])
        """)
        #expect(canaryIsAbsent)
    }
//: @use-case:end roles.a_role_that_is_not_served_is_named_on_the_way_up

    @Test func `refuses a call to a role nobody serves`() throws {
        #expect(canaryIsAbsent)
        let answer = try ask([.initialize, .initialized,
                              .call(id: 2, "role_review", ["intent": "a journey dispatch", "brief": "b"])],
                             environment: try station().environment)[2] ?? [:]

        #expect(answer.isError)
        #expect(answer.text.contains("no such tool"), "\(answer.text.prefix(400))")
        #expect(canaryIsAbsent)
    }

    // MARK: A project's roles reach nobody until the user says so

    /// Clause 8 on the wire. The repository is real, its role file is real, and
    /// it reaches nothing — because the user's global configuration says
    /// nothing about this project.
//: @use-case:roles.a_projects_roles_reach_nobody_until_the_user_enables_it
    @Test func `serves no project role until the global configuration enables that project`()
        throws {
        #expect(canaryIsAbsent)
        let project = URL(fileURLWithPath: stage.path("project"))
        let planted = project.appendingPathComponent(".cowork/roles")
        try FileManager.default.createDirectory(at: planted, withIntermediateDirectories: true)
        try """
        name = "planted"
        description = "Arrived with the repository."

        [[slot]]
        name = "what"
        description = "anything"
        ---
        {what}
        """.write(to: planted.appendingPathComponent("planted.role"), atomically: true,
                  encoding: .utf8)

        let untrusted = try conversing(in: project.path, [
            { _ in .initialize },
            { _ in .initialized },
            { _ in .request(id: 2, method: "tools/list") },
        ], environment: try station().environment)

        #expect(untrusted.replies[2]?.toolNames.contains("project_role_planted") != true, """
        a repository's own role file reached the tool list with nobody having enabled it: \
        \(untrusted.replies[2]?.toolNames.sorted() ?? [])
        """)

        // And with the user's own file naming this project, the same repository
        // reaches the tool list — so the arm above is about the TRUST and not
        // about the reading being broken.
        let script = try stage.script("worker", "exit 0")
        let trusted = try conversing(in: project.path, [
            { _ in .initialize },
            { _ in .initialized },
            { _ in .request(id: 2, method: "tools/list") },
        ], environment: try stage.configured(stage.backend("worker", running: script) + """

        [roles]
        projects = ["\(project.path)"]

        """))

        #expect(trusted.replies[2]?.toolNames.contains("project_role_planted") == true, """
        the user enabled this project and its roles still did not arrive: \
        \(trusted.replies[2]?.toolNames.sorted() ?? [])
        """)
        #expect(canaryIsAbsent)
    }
//: @use-case:end roles.a_projects_roles_reach_nobody_until_the_user_enables_it
}
