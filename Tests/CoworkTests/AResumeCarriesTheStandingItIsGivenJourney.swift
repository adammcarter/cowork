import Foundation
import Testing

/// ADR 025 clause 8, on the tool it actually names.
///
/// > *"Standing prose is not a public tool. It is an argument to `dispatch`,
/// > `follow_up`, and role tools."*
///
/// [ADR 031](../../docs/adrs/adrs/031-name-the-conversation-tools-for-liveness.md)
/// clause 2 renamed `follow_up` to `resume` and clause 6 says accepted prose is
/// not rewritten — so the clause reads, today, as `dispatch`, **`resume`**, and
/// role tools. Two of the three took it. `resume` declared `id`, `task` and
/// `acknowledge_changed_backend` and nothing else, so a caller who wanted the
/// same house rules on the second leg of a conversation had no way to say so and
/// no refusal telling them why.
///
/// ```
///   BEFORE                             AFTER
///   ──────                             ─────
///   dispatch  standing ✓               dispatch  standing ✓
///   role_*    standing ✓               role_*    standing ✓
///   resume    ✘ refused as a stray     resume    standing ✓
///                key nobody declares
/// ```
///
/// **Inheritance is unchanged and is the opposite claim.** A resume still starts
/// with no rules at all unless this call supplies them; what changes is only that
/// supplying them is now possible. Both halves are asserted here, because a build
/// that closed the clause by making the successor inherit the predecessor's prose
/// would satisfy a test that only asked whether the worker got a carrier.
@Suite
struct AResumeCarriesTheStandingItIsGivenJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private let subject = "resume carries standing"
    private var handle: String { "N-STANDING-CARRIED" }

    /// The resume rules, deliberately different bytes from any the predecessor
    /// could have carried: "the successor has SOME prose" and "the successor has
    /// THE prose this call sent" are different facts, and one payload cannot tell
    /// them apart.
    private var resumeRules: String {
        "RESUME RULES — \(standingSentinel) — supplied on the second leg\n"
    }

    private var predecessorRules: String {
        "PREDECESSOR RULES — \(standingSentinel) — supplied on the first leg only\n"
    }

    /// A worker that both issues a continuation handle and writes down the
    /// standing carrier it was handed — filed by PHASE, because the predecessor
    /// and the successor are the same script and a single witness file would let
    /// the second run's evidence be read as the first's.
    private func worker(_ name: String) throws -> String {
        try stage.script(name, """
        resumed=""
        carrier=""
        previous=""
        for argument in "$@"; do
          case "$previous" in
            --resume) resumed="$argument" ;;
            \(standingFlag)) carrier="$argument" ;;
          esac
          previous="$argument"
        done
        if [ -n "$resumed" ]; then phase=resumed; else phase=fresh; fi
        printf '%s' "$carrier" > "\(stage.path("\(name)"))-$phase-carrier"
        if [ -n "$carrier" ] && [ -f "$carrier" ]; then
          cat "$carrier" > "\(stage.path("\(name)"))-$phase-prose"
        fi
        if [ -n "$resumed" ]; then
          printf '{"session_id":"%s","text":"\(followUpPayload(subject)), resumed"}\\n' "$resumed"
        else
          printf '{"session_id":"%s","text":"\(followUpPayload(subject)), fresh"}\\n' '\(handle)'
        fi
        exit 0
        """)
    }

    /// A row that declares BOTH contracts: the continuation handle `resume`
    /// needs, and the standing mechanism cowork operates.
    private func wiredRow(_ name: String, running script: String) -> String {
        """
        [cli.\(name)]
        executable = "/bin/sh"
        args = ["\(script)", "{task}"]
        task_delivery = "argv"
        continuation_field = "session_id"
        resume_args = ["--resume", "{resume}"]
        standing_file = "{workspace}/.cowork-standing.md"
        standing_args = ["\(standingFlag)", "{standing_file}"]

        """
    }

    /// The same continuation contract with NO standing mechanism — the shape
    /// ADR 025 clause 2 says must refuse by name rather than run.
    private func unwiredRow(_ name: String, running script: String) -> String {
        """
        [cli.\(name)]
        executable = "/bin/sh"
        args = ["\(script)", "{task}"]
        task_delivery = "argv"
        continuation_field = "session_id"
        resume_args = ["--resume", "{resume}"]

        """
    }

    private func toolList(in environment: [String: String]) throws -> [String: Any] {
        try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .request(id: 2, method: "tools/list") },
        ], environment: environment)[2] ?? [:]
    }

    private func carrier(_ name: String, phase: String) -> String {
        (try? String(contentsOfFile: stage.path("\(name)-\(phase)-carrier"), encoding: .utf8)) ?? ""
    }

    private func prose(_ name: String, phase: String) -> Data? {
        FileManager.default.contents(atPath: stage.path("\(name)-\(phase)-prose"))
    }

    /// Resume with whatever arguments are named, and wait for the new dispatch.
    ///
    /// Written here rather than through `followedUp`, which declares no
    /// `standing`: a helper that could not send the argument could not produce
    /// the refusal this journey exists to remove.
    private func resumed(_ predecessor: String, task: String, standing: String?,
                         in environment: [String: String])
        throws -> (reply: [String: Any], status: String) {
        var arguments: [String: Any] = ["id": predecessor, "task": task,
                                        "intent": "a journey resume"]
        if let standing { arguments["standing"] = standing }
        let replies = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_resume", arguments) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment).replies
        let reply = replies[2] ?? [:]
        return (reply, reply.isError ? "" : (replies[3]?.text ?? ""))
    }

    @Test func `declares standing among the arguments a caller may send`() throws {
        let environment = try stage.configured(
            wiredRow("agent", running: try worker("schema")))
        let tool = try #require(try toolList(in: environment).tool("dispatch_resume"),
                                "resume is not in the tool list at all")
        let schema = try #require(tool["inputSchema"] as? [String: Any],
                                  "a tool with no declared schema is one a client must guess at")
        let properties = schema["properties"] as? [String: Any] ?? [:]
        let required = schema["required"] as? [String] ?? []

        #expect(properties["standing"] != nil, """
            ADR 025 clause 8 names `dispatch`, `follow_up` and role tools, and ADR 031 clause 2 \
            renamed `follow_up` to `resume`. A declared argument is the difference between a \
            caller who can send house rules on the second leg and one whose key is refused as \
            a stray: \(properties.keys.sorted())
            """)
        #expect(Set(required) == ["id", "task", "intent"], """
            and standing is OPTIONAL, because a resume with no rules is what saying nothing has \
            always meant. The label is not optional: a resumed dispatch shows up beside the \
            others and says what IT is for: \(required)
            """)
    }

    @Test func `hands the resumed worker exactly the prose this call supplied`() throws {
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
        let environment = try stage.configured(
            wiredRow("agent", running: try worker("carried")))

        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), first"),
                                             backend: "agent", in: environment)
        let next = try resumed(first.id, task: followUpPayload("\(subject), second"),
                               standing: resumeRules, in: environment)

        #expect(!next.reply.isError,
                "the resume was refused rather than admitted: \(next.reply.text)")
        #expect(!carrier("carried", phase: "resumed").isEmpty, """
            the resumed worker was handed no carrier path at all, so the prose reached it \
            through nothing
            """)
        #expect(prose("carried", phase: "resumed") == Data(resumeRules.utf8), """
            VERBATIM or not at all (ADR 025 clause 2). What the worker read at the carrier \
            must be the bytes this call sent, to the last one: \
            \(prose("carried", phase: "resumed")
                .map { String(decoding: $0, as: UTF8.self) } ?? "nothing was written down")
            """)
        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `still inherits nothing when the resume names no prose of its own`() throws {
        // The other half, and the one a wrong fix would break: the predecessor
        // ran WITH rules, and a successor that said nothing must get nothing.
        // Rules that silently survived a dispatch boundary are rules nobody chose.
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
        let environment = try stage.configured(
            wiredRow("agent", running: try worker("inherit")))

        let first = try standingDispatch(followUpPayload("\(subject), ruled"), to: "agent",
                                         prose: predecessorRules, in: environment)
        #expect(!first.wasRefused, "the predecessor never carried rules: \(first.refusal)")
        #expect(prose("inherit", phase: "fresh") == Data(predecessorRules.utf8), """
            the predecessor did read its own rules, or "the successor inherited nothing" is a \
            claim about a leg that never had any
            """)

        let next = try resumed(first.id, task: followUpPayload("\(subject), unruled"),
                               standing: nil, in: environment)
        #expect(!next.reply.isError, "the resume was refused: \(next.reply.text)")
        #expect(carrier("inherit", phase: "resumed").isEmpty, """
            the successor was handed a carrier it never asked for. `standing` is not inherited: \
            a rule that crossed a dispatch boundary on its own is a rule nobody chose
            """)
        #expect(!coworkStates("standing.requested", in: next.status),
                "and the record does not claim rules were requested: \(next.status)")
        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `refuses a row with no mechanism by name, before anything is launched`() throws {
        // ADR 025 clause 2 on the resume road. The refusal is the same refusal
        // `dispatch` makes, reached by the other route — and it must happen
        // ahead of the spawn, because for an argv backend the spawn IS the
        // disclosure and no later refusal takes it back.
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
        let environment = try stage.configured(
            unwiredRow("agent", running: try worker("unwired")))

        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), plain"),
                                             backend: "agent", in: environment)
        let next = try resumed(first.id, task: followUpPayload("\(subject), ruled"),
                               standing: resumeRules, in: environment)

        #expect(next.reply.isError, """
            a row declaring no standing mechanism ran the caller's work anyway, with the rules \
            they believed applied silently dropped — the exact shape ADR 025 exists to refuse: \
            \(next.reply.text)
            """)
        #expect(next.reply.text.contains("cli.standing-not-wired"), """
            and it is refused BY NAME, so the caller learns which half of their row is missing \
            rather than that something went wrong: \(next.reply.text)
            """)
        #expect(carrier("unwired", phase: "resumed").isEmpty
                    && prose("unwired", phase: "resumed") == nil, """
            the refusal happened before the launch. A build that spawned the worker and then \
            refused would have run the user's agent, and no later refusal takes that back
            """)
        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `refuses prose that instructs nothing rather than launching without it`() throws {
        // The admission gate is the SAME gate on both roads. An empty string is
        // not an absent argument: one is a caller saying nothing, the other is
        // prose with no instruction in it, and `dispatch` already tells them
        // apart by name. A resume that read one as the other would decide, in
        // the transport, that a caller who sent nothing meant to send something.
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
        let environment = try stage.configured(
            wiredRow("agent", running: try worker("empty")))

        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), plain"),
                                             backend: "agent", in: environment)
        let next = try resumed(first.id, task: followUpPayload("\(subject), blank"),
                               standing: "", in: environment)

        #expect(next.reply.isError, """
            an empty string is prose that instructs nothing, and a launch that carried it would \
            tell the caller their rules were delivered: \(next.reply.text)
            """)
        #expect(next.reply.text.contains("standing.empty"),
                "refused by the same name `dispatch` uses for it: \(next.reply.text)")
        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }
}
