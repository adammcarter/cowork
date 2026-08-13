import CoworkKit
import Foundation
import Testing

/// **A role is DATA, and everything about it is closed** (ADR 013 clauses 1, 4,
/// 5 and 10).
///
/// ```
///   name · description · slots · template      ALL a role file may carry
///   executable · backend · credential          NONE of these, ever
///   environment · profile · workspace          a role that could name one
///   timeout · standing · teardown · nested       would be choosing a worker
/// ```
///
/// The file is the one the v1 build agreed with the user: TOML front matter, a
/// line that is exactly `---`, then the template body. What v2 changes is what
/// the front matter may say — a slot is a declared object rather than a bare
/// name, and `standing` is refused outright, because ADR 013 clause 1 puts it in
/// the list of things a role may never contain.
///
/// **Every rule here fails CLOSED.** A role cowork cannot fully validate is not
/// exposed at all, rather than exposed in a degraded form: the tool list is the
/// orchestrator's prompt surface, and half a role there is a tool that misleads
/// the caller about what it will do.
@Suite
struct ARoleIsDataAndItsSlotsAreClosedTests {

    /// The shape every arm below starts from — two slots, one of them optional,
    /// and a template that references both.
    private static let wellFormed = """
    name = "review"
    description = "Review a target against a brief."

    [[slot]]
    name = "brief"
    description = "The shared brief."

    [[slot]]
    name = "target"
    description = "What to review."
    required = false
    ---
    Brief:
    {brief}

    Target:
    {target}
    """

    /// The same shape, carrying the one key clause 1 no longer forbids.
    private static let withStanding = """
    name = "review"
    description = "Review a target against a brief."
    standing = "Re-read the plan before every step.\\n"

    [[slot]]
    name = "brief"
    description = "The shared brief."
    ---
    Brief:
    {brief}
    """

    private func parsed(_ text: String = wellFormed) throws -> Role {
        try Role.parse(text, origin: .global)
    }

    // MARK: What a role IS

    @Test func `carries a name, a description, its slots and its template`() throws {
        let role = try parsed()

        #expect(role.name == "review")
        #expect(role.description == "Review a target against a brief.")
        #expect(role.slots.map(\.name) == ["brief", "target"], """
        slots keep the order the file declares them in: \(role.slots.map(\.name))
        """)
        #expect(role.slots.map(\.required) == [true, false], """
        a slot is required unless the file says otherwise: \(role.slots.map(\.required))
        """)
        #expect(role.template.contains("{brief}"), """
        the template is kept with its placeholders intact: \(role.template)
        """)
    }

    /// The `role_` namespace, and the one thing it guarantees: a role cannot
    /// name a core tool. Neither prefix can ever collide with `dispatch`,
    /// `status`, `reply` or any other core name, whatever a file is called.
    @Test(arguments: [(Role.Origin.global, "role_review"),
                      (Role.Origin.project, "project_role_review")])
    func `becomes one namespaced tool, by origin`(origin: Role.Origin, tool: String) throws {
        let role = try Role.parse(Self.wellFormed, origin: origin)
        #expect(role.tool == tool)
        #expect(role.origin == origin)
    }

    /// The digest is over the FILE, so a role edited in any way at all is a
    /// different digest — that is what lets a settled dispatch say which
    /// template produced it without the file still being there (clause 6).
    @Test func `digests the file it was read from`() throws {
        let one = try parsed()
        let same = try parsed()
        let edited = try parsed(Self.wellFormed.replacingOccurrences(
            of: "Review a target", with: "Review one target"))

        #expect(one.digest == same.digest, "the same bytes must digest the same")
        #expect(one.digest != edited.digest, """
        an edited role kept its digest, so a dispatch could name a template that no longer \
        says what it said: \(one.digest)
        """)
        #expect(one.digest.hasPrefix("sha256:"), """
        the digest names the function that produced it: \(one.digest)
        """)
    }

    // MARK: What a role file MAY carry — its own standing (clause 1, amended)

    /// **`standing` moved from the prohibition to the schema**, and this is the
    /// arm that says so.
    ///
    /// `standing` means "in front of the worker on EVERY turn"; a template body
    /// applies once, on the first. So a role whose whole purpose is a set of
    /// operating rules — re-read the plan before each step, never work from
    /// memory of it — could DESCRIBE those rules and then watch them fade,
    /// which is the one thing that role must not do. ADR 025 clause 9 had
    /// already said a role may carry standing prose; ADR 013 clause 1 said it
    /// may not. This is the side that had to move.
    @Test func `carries its own standing prose, verbatim`() throws {
        let role = try parsed(Self.withStanding)

        #expect(role.standing == "Re-read the plan before every step.\n", """
            a role's standing is kept exactly as written, because it is the same caller-facing \
            prose ADR 025 clause 2 carries verbatim or refuses: \
            \(role.standing ?? "nothing was parsed at all")
            """)
    }

    @Test func `has no standing at all when its file declares none`() throws {
        #expect(try parsed().standing == nil, """
            absent and empty are different answers everywhere else standing is read, and a role \
            that invented an empty rule set would be handing every worker a file with nothing in it
            """)
    }

    /// Fails closed (clause 10), and for the reason `dispatch` refuses the same
    /// two shapes by name: prose that instructs nothing is not an absent
    /// argument, and prose cut in half is worse than prose that never came.
    @Test func `refuses a standing key that instructs nothing`() throws {
        #expect(throws: Role.Refused.emptyStanding) {
            try Role.parse(Self.withStanding.replacingOccurrences(
                of: "standing = \"Re-read the plan before every step.\\n\"",
                with: "standing = \"\""), origin: .global)
        }
    }

    @Test func `refuses standing past the ceiling rather than trimming it`() throws {
        let oversized = String(repeating: "x", count: Role.templateCeilingBytes + 1)
        #expect(throws: Role.Refused.oversizedStanding(bytes: Role.templateCeilingBytes + 1)) {
            try Role.parse(Self.withStanding.replacingOccurrences(
                of: "standing = \"Re-read the plan before every step.\\n\"",
                with: "standing = \"\(oversized)\""), origin: .global)
        }
    }

    /// The standing goes through the SAME substitution pass as the template, so
    /// a role's rules can name the caller's own values.
    ///
    /// It has to: a build that carried standing unrendered would deliver the
    /// literal characters `{brief}` to a worker as one of its every-turn rules,
    /// which is a hole in the rules rather than a rule.
    @Test func `substitutes the caller's values into its standing too`() throws {
        let role = try Role.parse(Self.withStanding.replacingOccurrences(
            of: "Re-read the plan before every step.\\n",
            with: "Hold to this brief on every turn: {brief}"), origin: .global)

        #expect(try role.renderStanding(["brief": "be exact"])
            == "Hold to this brief on every turn: be exact")
        #expect(try role.render(["brief": "be exact"]).contains("be exact"), """
            and the template is still rendered the way it always was
            """)
    }

    @Test func `refuses standing that references a slot it never declared`() throws {
        #expect(throws: Role.Refused.undeclaredPlaceholder("nowhere")) {
            try Role.parse(Self.withStanding.replacingOccurrences(
                of: "Re-read the plan before every step.\\n",
                with: "{nowhere}"), origin: .global)
        }
    }

    @Test func `renders no standing for a role that declares none`() throws {
        #expect(try parsed().renderStanding(["brief": "be exact"]) == nil)
    }

    // MARK: What a role file may NOT carry (clause 1)

    /// Each of these is a thing ADR 013 clause 1 says a role does not contain.
    /// Refused BY NAME rather than passed over, because a role file that names
    /// a backend and is served anyway is one whose author believes it chose the
    /// worker.
    ///
    /// **`standing` is deliberately no longer on this list** and is covered
    /// above instead. Everything else clause 1 named stays exactly as forbidden
    /// as it was: the amendment moved ONE item, and a build that read it as
    /// licence to open the schema would be a role able to choose its own worker.
    @Test(arguments: ["executable", "backend", "credential", "environment", "profile",
                      "workspace", "timeout_seconds", "teardown", "dispatch"])
    func `refuses a key that would make it more than a template`(key: String) throws {
        let text = Self.wellFormed.replacingOccurrences(
            of: "description = \"Review a target against a brief.\"",
            with: "description = \"Review a target against a brief.\"\n\(key) = \"anything\"")

        #expect(throws: Role.Refused.unknownKey(key)) {
            try Role.parse(text, origin: .global)
        }
    }

    /// The other half of clause 1, and the half the front matter's closed schema
    /// cannot reach: a role may not carry a `standing` KEY, and it may not
    /// declare a SLOT called `standing` either.
    ///
    /// ```
    ///   standing = "..."          refused — role.unknown-key
    ///   [[slot]] name="standing"  refused — role.slot-is-a-dispatch-choice
    /// ```
    ///
    /// A slot by one of these names would put a choice the CALLER makes into the
    /// template's own schema, where the role's author decides what it means —
    /// and clause 3's whole point is that the orchestrator still chooses the
    /// backend and the workspace. The role tool serves all five of these names
    /// itself (ADR 016 clause 12), so a role declaring one would also be
    /// shadowing an argument that is already there.
    ///
    /// **Written out rather than parameterised over `Role.dispatchChoices`.**
    /// Driving this from the set under test is a test that cannot fail: remove
    /// `standing` from the set and the loop simply stops asking about it,
    /// reporting green for the case it no longer covers. The list is spelled
    /// here so shrinking the product's set reddens this test rather than
    /// shrinking it.
    @Test(arguments: ["backend", "workspace", "interactive", "standing", "teardown"])
    func `refuses a slot named after a dispatch choice the caller makes`(name: String) throws {
        let text = Self.wellFormed.replacingOccurrences(
            of: "name = \"brief\"", with: "name = \"\(name)\"")
            .replacingOccurrences(of: "{brief}", with: "{\(name)}")

        #expect(throws: Role.Refused.slotNameIsADispatchChoice(name)) {
            try Role.parse(text, origin: .global)
        }
    }

    @Test(arguments: ["kind", "type", "extra"])
    func `refuses a slot key it does not declare`(key: String) throws {
        let text = Self.wellFormed.replacingOccurrences(
            of: "description = \"The shared brief.\"",
            with: "description = \"The shared brief.\"\n\(key) = \"anything\"")

        #expect(throws: Role.Refused.unknownSlotKey(key)) {
            try Role.parse(text, origin: .global)
        }
    }

    // MARK: Failing closed (clause 10)

    @Test func `refuses a file with no separator at all`() throws {
        #expect(throws: Role.Refused.missingSeparator) {
            try Role.parse("name = \"x\"\ndescription = \"y\"\n", origin: .global)
        }
    }

    @Test func `refuses a file whose front matter is not TOML`() throws {
        #expect(throws: Role.Refused.malformedFrontMatter) {
            try Role.parse("name = = =\n---\nbody\n", origin: .global)
        }
    }

    @Test(arguments: ["", "Review", "re view", "review-one", "1review", "role_review",
                      "réview"])
    func `refuses a name that cannot be one tool`(name: String) throws {
        let text = Self.wellFormed.replacingOccurrences(of: "name = \"review\"",
                                                        with: "name = \"\(name)\"")
        #expect(throws: Role.Refused.self) { try Role.parse(text, origin: .global) }
    }

    @Test func `refuses a template that references a slot it never declared`() throws {
        let text = Self.wellFormed + "\n\nAlso: {nowhere}\n"

        #expect(throws: Role.Refused.undeclaredPlaceholder("nowhere")) {
            try Role.parse(text, origin: .global)
        }
    }

    @Test func `refuses two slots with the same name`() throws {
        let text = Self.wellFormed.replacingOccurrences(of: "name = \"target\"",
                                                        with: "name = \"brief\"")
        #expect(throws: Role.Refused.duplicateSlot("brief")) {
            try Role.parse(text, origin: .global)
        }
    }

    @Test func `refuses a slot with no description`() throws {
        let text = Self.wellFormed.replacingOccurrences(
            of: "description = \"The shared brief.\"\n", with: "")
        #expect(throws: Role.Refused.slotWithoutDescription("brief")) {
            try Role.parse(text, origin: .global)
        }
    }

    /// A ceiling, because the template travels into a dispatch and the
    /// description travels into every `tools/list` the orchestrator reads.
    @Test func `refuses a template past the ceiling rather than trimming it`() throws {
        let huge = String(repeating: "x", count: StandingProse.ceilingBytes + 1)
        #expect(throws: Role.Refused.self) {
            try Role.parse(Self.wellFormed + huge, origin: .global)
        }
    }

    @Test func `refuses a description past the ceiling rather than trimming it`() throws {
        let huge = String(repeating: "x", count: Role.descriptionCeilingBytes + 1)
        let text = Self.wellFormed.replacingOccurrences(
            of: "description = \"Review a target against a brief.\"",
            with: "description = \"\(huge)\"")
        #expect(throws: Role.Refused.self) { try Role.parse(text, origin: .global) }
    }

    @Test func `refuses a template with nothing in it`() throws {
        #expect(throws: Role.Refused.emptyTemplate) {
            try Role.parse("name = \"x\"\ndescription = \"y\"\n---\n   \n", origin: .global)
        }
    }

    // MARK: Rendering is deterministic (clause 5)

    @Test func `substitutes every declared slot and nothing else`() throws {
        let rendered = try parsed().render(["brief": "be careful", "target": "the parser"])

        #expect(rendered == """
        Brief:
        be careful

        Target:
        the parser
        """)
    }

    /// The recursion rule (clause 10). A value is inserted VERBATIM and is
    /// never rescanned, so a caller cannot smuggle a second substitution — nor
    /// reach a slot they did not fill — through the text of a value.
    @Test func `never re-expands a value that looks like a placeholder`() throws {
        let rendered = try parsed().render(["brief": "{target}", "target": "T"])

        #expect(rendered.contains("Brief:\n{target}"), """
        a value that looked like a placeholder was expanded a second time: \(rendered)
        """)
    }

    /// The escape (clause 5). Doubling is how a template says a literal brace,
    /// and it is the only escape there is.
    @Test func `reads doubled braces as one literal brace`() throws {
        let text = """
        name = "x"
        description = "y"

        [[slot]]
        name = "a"
        description = "d"
        ---
        {{a}} is literal, {a} is not
        """

        #expect(try Role.parse(text, origin: .global).render(["a": "V"])
            == "{a} is literal, V is not")
    }

    @Test func `renders an optional slot nobody filled as nothing`() throws {
        let rendered = try parsed().render(["brief": "B"])

        #expect(rendered == """
        Brief:
        B

        Target:

        """)
    }

    @Test func `refuses a required slot nobody filled`() throws {
        #expect(throws: Role.Unfilled.missingSlot("brief")) {
            try parsed().render(["target": "T"])
        }
    }

    @Test func `refuses a value for a slot it never declared`() throws {
        #expect(throws: Role.Unfilled.unknownSlot("elsewhere")) {
            try parsed().render(["brief": "B", "target": "T", "elsewhere": "X"])
        }
    }
}
