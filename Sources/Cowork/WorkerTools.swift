import CoworkKit
import Foundation
import MCP

/// THE TOOLS A CHILD WORKER GETS, and the only ones.
///
/// **A separate surface from the parent's, deliberately.** Cowork's own
/// thirteen tools belong to whoever is running the work: they start dispatches,
/// cancel them, list them, read their transcripts. A worker holding those could
/// cancel its siblings, or dispatch work of its own that nobody asked for. So a
/// child is not given a narrowed version of that surface — it is given a
/// different one, with no member in common.
///
/// Three tools, and the NAME says the consequence:
///
/// ```
///   tell_parent   the worker keeps working. Fire and continue.
///   ask_parent    the worker STOPS HERE until an answer comes back.
///   finish        the worker is done and says how it went.
/// ```
///
/// That is the whole vocabulary, and the split is not stylistic: a reader
/// learns whether it must act from WHICH tool was called, never by reading
/// prose to find out. It is the same reason the declaration channel is a
/// structured statement rather than a formatting convention (ADR 026 clause 3)
/// — a convention the model must remember through a long run fails silently
/// late, in exactly the runs that most need it.
enum ChildTool: String, CaseIterable, Sendable {
    case tell = "tell_parent"
    case ask = "ask_parent"
    case finish

    /// What a person reads in a tool picker, in their words rather than ours.
    var title: String {
        switch self {
        case .tell: "Tell the parent something and carry on"
        case .ask: "Ask the parent and wait for the answer"
        case .finish: "Report how the work went and what it produced"
        }
    }

    /// The one-line promise, and for `ask` the warning that it blocks. A model
    /// choosing between these has to know that one of them stops it.
    var summary: String {
        switch self {
        case .tell:
            """
            Send a message to whoever dispatched you and CARRY ON WORKING. \
            Returns straight away. Use it for progress worth knowing, findings, \
            decisions you took, and things that look wrong but did not stop you. \
            Nobody is obliged to answer, so never use this to ask for something.
            """
        case .ask:
            """
            Ask whoever dispatched you a question and WAIT HERE FOR THE ANSWER. \
            This call does not return until they reply, which may be a long \
            time. Use it when you genuinely cannot proceed correctly without a \
            decision or a fact only they have. If you can make a reasonable \
            choice yourself, make it and say so with tell_parent instead.
            """
        case .finish:
            """
            Report how the work went and what you produced. Call this once, as \
            the last thing you do. It does not end your process: cowork settles \
            the dispatch when you exit, and this is what tells it how to judge \
            the ending and what you left behind.
            """
        }
    }

    /// A drawing, through the same helper the parent's tools use, so a client
    /// that renders one renders all of them the same way.
    var icon: ToolIcon {
        switch self {
        case .tell: ToolIcon(drawing: "📣")
        case .ask: ToolIcon(drawing: "🙋")
        case .finish: ToolIcon(drawing: "🏁")
        }
    }

    /// THE THREE WORDS `finish` TAKES, off the record's own vocabulary rather
    /// than typed out beside it.
    ///
    /// Derived, so the schema a model reads and the enum the channel decodes
    /// cannot drift: a fourth ending added to `WorkerDeclaration.Stop` appears
    /// here without anybody remembering to add it, and a word offered here that
    /// the channel would refuse cannot exist.
    ///
    /// `needs_input` is filtered OUT, and it is the one deliberate subtraction.
    /// A worker that needs an answer has not finished — it is waiting, which is
    /// `ask_parent`'s job — and offering it as an ENDING would let a model
    /// declare a question and then exit, leaving a `needs_input` dispatch whose
    /// worker is gone and whose question nobody asked. The channel still accepts
    /// it from a worker writing `declaration.json` by hand, which is the route
    /// that has always meant "I stopped, and here is why".
    static var outcomes: [String] {
        WorkerDeclaration.Stop.allCases
            .filter { $0 != .needsInput }
            .map(\.rawValue)
    }

    /// What the tool takes.
    ///
    /// Every field is REQUIRED and none has a default, on the rule the parent's
    /// schemas keep: a defaulted field is a decision cowork made on the
    /// caller's behalf and did not tell it about.
    var arguments: Value {
        switch self {
        case .tell:
            .object([
                "type": .string("object"),
                "properties": .object([
                    "level": .object([
                        "type": .string("string"),
                        "enum": .array(WorkerMessage.Level.allCases.map { .string($0.rawValue) }),
                        "description": .string(
                            "How loud this is. `info` for progress and findings, `warn` for "
                            + "something that looks wrong but did not stop you, `error` for "
                            + "something that IS wrong. It says nothing about whether anybody "
                            + "must act: nobody answers a tell_parent."),
                    ]),
                    "message": .object([
                        "type": .string("string"),
                        "description": .string(
                            "What you have to say, in plain words, written for a person who is "
                            + "not watching you work."),
                    ]),
                ]),
                "required": .array([.string("level"), .string("message")]),
                "additionalProperties": .bool(false),
            ])
        case .ask:
            .object([
                "type": .string("object"),
                "properties": .object([
                    "question": .object([
                        "type": .string("string"),
                        "description": .string(
                            "What you need to know, as one clear question. Say what you will do "
                            + "with each answer, so a short reply is enough."),
                    ]),
                ]),
                "required": .array([.string("question")]),
                "additionalProperties": .bool(false),
            ])
        case .finish:
            .object([
                "type": .string("object"),
                "properties": .object([
                    "outcome": .object([
                        "type": .string("string"),
                        "enum": .array(Self.outcomes.map { .string($0) }),
                        "description": .string(
                            "`succeeded` if the work is done, `failed` if you tried and it did "
                            + "not work, `blocked` if you could not proceed at all because you "
                            + "lacked access or a capability. `blocked` is not failure: it says "
                            + "what must change is the grant, not the attempt."),
                    ]),
                    "summary": .object([
                        "type": .string("string"),
                        "description": .string(
                            "What happened, in a few plain sentences, for somebody who did not "
                            + "watch. Not a log and not a transcript."),
                    ]),
                    "deliverables": .object([
                        "type": .string("array"),
                        "description": .string(
                            "What you actually produced, one entry each. A file you wrote, a "
                            + "branch you pushed, a finding worth carrying forward. Empty if "
                            + "you produced nothing, which is a real answer. At most "
                            + "\(DeclarationChannel.maximumDeliverables), and a longer list is "
                            + "REFUSED rather than trimmed — say the rest in the summary."),
                        "items": .object([
                            "type": .string("object"),
                            "properties": .object([
                                "name": .object([
                                    "type": .string("string"),
                                    "description": .string(
                                        "What it is, in a few words: a path, a branch, a title."),
                                ]),
                                "detail": .object([
                                    "type": .string("string"),
                                    "description": .string(
                                        "One line saying what it is for or what changed."),
                                ]),
                            ]),
                            "required": .array([.string("name"), .string("detail")]),
                            "additionalProperties": .bool(false),
                        ]),
                    ]),
                ]),
                "required": .array([.string("outcome"), .string("summary"),
                                    .string("deliverables")]),
                "additionalProperties": .bool(false),
            ])
        }
    }

    /// What the tool promises about the world.
    ///
    /// `ask` is NOT read-only and NOT idempotent: it puts a question in front of
    /// a person and waits, and asking twice asks twice. `tell` and `finish`
    /// write to this dispatch's own record and nothing else, so neither is
    /// destructive and neither reaches beyond the run that called it.
    ///
    /// `finish` is idempotent and that is now enforced rather than asserted: the
    /// statement is written with `O_EXCL`, so a second call with the same
    /// arguments is refused and changes nothing.
    ///
    /// **`readOnlyHint` IS FALSE AND THE COST OF THAT IS KNOWN.** Reported by a
    /// parallel spike on 2026-09-04, measured against codex 0.149.0 and not
    /// re-measured here: `codex exec` forces `approval_policy=never`
    /// non-interactively and then refuses to call any MCP tool not annotated
    /// `readOnlyHint: true` — "MCP tool call requires approval, but approval
    /// policy is never" — with neither `default_tools_approval_mode` nor a
    /// per-tool `approval_mode` overriding it. So as these stand, no codex
    /// worker can call any of the three.
    ///
    /// The annotation stays false, because it is true: these write a file that
    /// decides how a dispatch's ending is judged. Claiming read-only to slip an
    /// approval gate would be a lie told to a client that may then cache, retry
    /// or parallelise on the strength of it — and a write-once statement is
    /// exactly the wrong thing to have retried. Cowork does not overclaim to
    /// get past a gate; the whole `finish_reason_only` distinction in
    /// `Verdict.Strength` exists for the same reason.
    ///
    /// **A codex worker is not shut out.** The declaration channel is a FILE and
    /// always was: `$COWORK_DECLARE_PATH` and `$COWORK_DECLARE_TOKEN` are in
    /// every worker's environment, and a statement written there is read,
    /// bounded and refused by exactly the same rules as one written through this
    /// tool — that is what `DeclarationChannel.fault(in:)` being enforced at
    /// BOTH doors buys. The tool is the ergonomic route, not the only one.
    ///
    /// Changing this is one word per case below, if the owner decides
    /// otherwise.
    var annotations: Tool.Annotations {
        switch self {
        case .tell:
            .init(title: title, readOnlyHint: false, destructiveHint: false,
                  idempotentHint: false, openWorldHint: false)
        case .ask:
            .init(title: title, readOnlyHint: false, destructiveHint: false,
                  idempotentHint: false, openWorldHint: true)
        case .finish:
            .init(title: title, readOnlyHint: false, destructiveHint: false,
                  idempotentHint: true, openWorldHint: false)
        }
    }

    var declared: Tool {
        Tool(name: rawValue, title: title, description: summary,
             inputSchema: arguments, annotations: annotations, icons: [drawn(icon)])
    }

    static var all: [Tool] { allCases.map(\.declared) }
}
