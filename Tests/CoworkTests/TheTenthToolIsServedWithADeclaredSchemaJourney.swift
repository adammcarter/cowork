//: @use-case:dispatch.continuation.follow_up_is_the_tenth_tool_and_declares_its_arguments
import Foundation
import Testing

/// The journey for
/// `dispatch.continuation.follow_up_is_the_tenth_tool_and_declares_its_arguments`.
///
/// **v2 serves tools, and `resume` is among them.** A tool nobody lists is a
/// tool no agent can find, and this one exists to be found by an agent that has
/// just been told a dispatch finished. The tool count below is a deliberate
/// tripwire: when a twelfth tool lands, the number moves here too.
///
/// The tool is `resume` and not `follow_up` because ADR 031 clause 2 renamed it,
/// and clause 4 removed the old name rather than aliasing it: a surface serving
/// both spellings teaches callers that either is correct. `follow_up` said a
/// sequence and not a mechanism — replying to a live worker is also following
/// up, in ordinary English — and the whole point of the pair is that one of them
/// keeps the worker alive and the other does not. So this suite pins BOTH halves:
/// `dispatch_resume` is served, and `follow_up` is refused rather than answered.
///
/// **What the refusal SAYS has since moved.** Clause 4 left a caller reading
/// `no such tool`, which is true and no help — it has to go back to `tools/list`
/// and work out which word replaced its one. Since the tools were grouped into
/// families, every retired spelling is refused with the tool that replaced it
/// named exactly. Removed still means removed: the arm runs nothing and mints
/// nothing.
///
/// The schema is the other half. Every tool in this build refuses a key nobody
/// declared, by name, for the reason ADR 016 clause 4 gives: a caller who
/// misspells the override, or who sends the boolean the design deliberately
/// replaced, must learn that rather than get an unacknowledged launch under a
/// different meaning.
///
/// ```
///   id                            REQUIRED   the dispatch to continue
///   task                          REQUIRED   the caller's NEW work
///   acknowledge_changed_backend   optional   the transition they were shown
///   additionalProperties          false      a key nobody declares is refused
/// ```
///
/// It also pins the one capability fact this slice moves. `capabilities` says
/// `resume: not_declared` for every row today, and says so because "no row can
/// declare it yet, which is a fact about the format and not a verdict about the
/// backend". A row that declares both halves of the contract can declare it
/// now, and a tool that went on saying `not_declared` would be reporting the
/// absence of a mechanism it had just been given.
@Suite
struct TheTenthToolIsServedWithADeclaredSchemaJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private let subject = "the tenth tool"

    private func world(declaringTheContract declared: Bool = true) throws -> [String: String] {
        let image = try stage.continuationExecutable(
            "tenth", ContinuationWorkers.echoing("T-HANDLE", saying: followUpPayload(subject)))
        return try stage.configured(
            declared
                ? stage.continuingBackend("agent", running: image)
                : stage.backend("agent", running: image))
    }

    /// A world whose row declares exactly ONE half of the continuation contract.
    ///
    /// `continuingBackend` cannot express it — it writes both keys, which is the
    /// whole of what it is for — so the lonely key is appended to a plain row
    /// here, spelled the way the format spells it. A half-declared row is
    /// reported as unperformed at load rather than refused, so the server still
    /// serves and `capabilities` still has to answer for the row.
    private func world(declaringOnly half: String) throws -> [String: String] {
        let image = try stage.continuationExecutable(
            "half", ContinuationWorkers.echoing("T-HANDLE", saying: followUpPayload(subject)))
        return try stage.configured(stage.backend("agent", running: image) + half + "\n")
    }

    private func toolList(in environment: [String: String]) throws -> [String: Any] {
        try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .request(id: 2, method: "tools/list") },
        ], environment: environment)[2] ?? [:]
    }

    @Test func `serves thirteen tools, with resume among them and follow_up gone`() throws {
        let listed = try toolList(in: try world())

        #expect(listed.toolNames.contains("dispatch_resume"),
                "a tool nobody lists is a tool no agent can find: \(listed.toolNames)")
        #expect(!listed.toolNames.contains("follow_up"), """
        the old name is REMOVED, not aliased (ADR 031 clause 4). A surface serving both \
        spellings teaches callers that either is correct and doubles every future contract \
        question: \(listed.toolNames.sorted())
        """)
        #expect(listed.toolNames.count == 13,
                """
                thirteen tools are served once `tags` lands. The count is asserted so a tool \
                added or lost by accident is a failing test rather than a surprise: \
                \(listed.toolNames.sorted())
                """)
        #expect((listed.tool("backend_list")?["description"] as? String)?
            .contains("no endpoint is contacted") == false,
            "the served capabilities description still denies its live probes")
    }

    /// ADR 031 clause 4, and it needs its own test because absence from the tool
    /// LIST is not refusal at the CALL. A server can advertise ten names and
    /// still answer an eleventh, and a caller who kept using `follow_up` would
    /// never find out — which is precisely the "either spelling is correct"
    /// the clause removes the name to prevent.
    @Test func `refuses the old name by name rather than answering it anyway`() throws {
        let environment = try world()
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), first"),
                                             backend: "agent", in: environment)
        let old = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "follow_up",
                         ["id": first.id, "task": followUpPayload("\(subject), old name")]) },
        ], environment: environment)[2] ?? [:]

        #expect(old.isError, """
        `follow_up` was REMOVED, not aliased. A build that still answers it serves two \
        spellings of one tool, which is the thing clause 4 exists to stop: \(old.text)
        """)
        #expect(old.text.contains("dispatch_resume"), """
        and the refusal NAMES the tool that replaced it. Clause 4 removed the old spelling \
        and left a caller reading `no such tool`, which is true and no help: it has to go \
        back to `tools/list` and work out which word replaced its one. Removed still means \
        removed — this arm runs nothing and mints nothing — but it costs one sentence to \
        say where the work went: \(old.text)
        """)
    }

    @Test func `declares id and task as required and the acknowledgement as optional`() throws {
        let tool = try #require(try toolList(in: try world()).tool("dispatch_resume"),
                                "resume is not in the tool list at all")
        let schema = try #require(tool["inputSchema"] as? [String: Any],
                                  "a tool with no declared schema is a tool a client must guess at")
        let properties = schema["properties"] as? [String: Any] ?? [:]
        let required = schema["required"] as? [String] ?? []

        #expect(properties["id"] != nil && properties["task"] != nil,
                "both halves of the call are declared: \(properties.keys.sorted())")
        #expect(Set(required) == ["id", "task", "intent"],
                """
                the task is the caller's NEW one and there has to be one, and so is the label \
                that says what it is for; the acknowledgement is optional because it is the \
                answer to a refusal that has not happened yet: \
                \(required)
                """)
        #expect(properties[FollowUpRefusal.override] != nil,
                """
                the override is DECLARED, so asking to resume anyway is something a caller can \
                do rather than a key that is silently dropped: \(properties.keys.sorted())
                """)
        #expect(schema["additionalProperties"] as? Bool == false,
                "a key nobody declares is a key nobody reads: \(schema)")
    }

    @Test func `refuses a key it does not declare rather than passing over it`() throws {
        let environment = try world()
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), first"),
                                             backend: "agent", in: environment)
        let strayed = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_resume",
                         ["intent": "a journey dispatch", "id": first.id, "task": followUpPayload("\(subject), stray"),
                          "acknowledge_backend_changed": true]) },
        ], environment: environment)[2] ?? [:]

        #expect(strayed.isError,
                """
                a transposed override is exactly the misspelling that must not launch: \
                accepting it and passing over it would resume across a change nobody \
                acknowledged: \(strayed.text)
                """)
        #expect(strayed.text.contains("acknowledge_backend_changed"),
                "and the refusal names the key it did not read: \(strayed.text)")
    }

    @Test func `refuses the boolean the design deliberately replaced`() throws {
        let environment = try world()
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), first"),
                                             backend: "agent", in: environment)
        let bare = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_resume",
                         ["intent": "a journey dispatch", "id": first.id, "task": followUpPayload("\(subject), bare"),
                          FollowUpRefusal.override: true]) },
        ], environment: environment)[2] ?? [:]

        #expect(bare.isError,
                """
                a boolean establishes only that somebody sent `true` — not that they saw THIS \
                change. The argument names a transition or it is not an acknowledgement: \
                \(bare.text)
                """)
        #expect(bare.text.contains(FollowUpRefusal.override),
                """
                and the refusal is about the SHAPE of the acknowledgement, so the caller \
                learns what to send instead rather than that something went wrong: \(bare.text)
                """)
    }

    @Test func `answers resume from what the row declares rather than from the format`() throws {
        // Both sides of one fact, in one test on purpose. The first assertion
        // alone is satisfied by hard-coding a cheerier word; the second alone
        // is satisfied by the build that ships today. Together they say the
        // answer is read off the row.
        let declaring = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "backend_list", ["backend": "agent"]) },
        ], environment: try world())[2]?.text ?? ""
        let silent = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "backend_list", ["backend": "agent"]) },
        ], environment: try world(declaringTheContract: false))[2]?.text ?? ""

        #expect(!declaring.contains("resume: not_declared"),
                """
                `resume: not_declared` was true because no row COULD declare it. This one \
                declares `continuation_field` and `resume_args` both, and a capability tool \
                that went on reporting the absence would be describing the format it \
                replaced: \(declaring)
                """)
        #expect(silent.contains("resume: not_declared"),
                """
                and a row that declares neither key still declares no continuation mechanism \
                — saying otherwise would report a capability a caller cannot use: \(silent)
                """)
    }

    @Test(arguments: ["continuation_field = \"session_id\"",
                      "resume_args = [\"--resume\", \"{resume}\"]"])
    func `a row declaring one half of the continuation contract declares no mechanism`(
        half: String
    ) throws {
        // The pair above has BOTH keys or NEITHER, and neither of those worlds
        // can tell a build reading "one key is enough" apart from one that
        // requires both — they agree on every row that declares two and on every
        // row that declares none. A row naming exactly one tells them apart, and
        // it is the row that matters: cowork reads the handle out of the field a
        // row names and puts it back through the arguments a row declares, so a
        // row naming one of them has cowork operating half a mechanism, which is
        // no mechanism. `carriesStanding` keeps the same rule for the same
        // reason.
        let answered = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "backend_list", ["backend": "agent"]) },
        ], environment: try world(declaringOnly: half))[2]?.text ?? ""

        #expect(answered.contains("resume: "), """
        the half-declared row produced no `resume` line at all, so nothing below is about what \
        cowork says of it — a file this build could not read is a different failure from a row \
        it reports honestly: \(answered)
        """)
        #expect(answered.contains("resume: not_declared"), """
        the row declares `\(half)` and nothing else of the contract. Reporting a continuation \
        here offers a caller a mechanism that cannot run: cowork would be reading a handle it \
        has nowhere to send back, or declaring somewhere to send one it never read: \(answered)
        """)
    }
}
//: @use-case:end dispatch.continuation.follow_up_is_the_tenth_tool_and_declares_its_arguments
