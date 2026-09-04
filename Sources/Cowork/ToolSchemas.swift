import CoworkKit
import Foundation
import MCP

// The tool surface that belongs to no one connection: the argument schemas
// every station advertises, the vocabularies that enforce them, and the
// renderings that turn an answer into a result. Nothing here reads a
// configuration, a records root, or an identity — which is exactly why one
// daemon serving many sessions can share it.

let coworkReleaseVersion = "0.2.0"
func loggable(_ event: DiagnosticEvent) -> Value {
    var object: [String: Value] = ["event": .string(event.name)]
    for (key, field) in event.fields {
        object[key] = switch field {
        case let .word(word): .string(word)
        case let .count(count): .int(count)
        }
    }
    return .object(object)
}
/// One of cowork's two family pictures, as the transport carries an icon.
///
/// The translation and nothing else, which is this file's whole job: the
/// drawing, the MIME type and the sizes are CoworkKit's, beside the names and
/// the hints they belong to, because a picture written here would be a second
/// place for a tool's family to be decided.
func drawn(_ icon: ToolIcon) -> Icon {
    Icon(src: icon.source, mimeType: icon.mimeType, sizes: icon.sizes)
}

/// The four schema fragments a role tool shares with `dispatch`, written ONCE.
///
/// ADR 013 clause 3 says a role tool's dispatch choices are "governed by the
/// core `dispatch` contract", and one spelling is how that is guaranteed rather
/// than asserted: a second copy is a surface that can drift, and the drift
/// would show up as a role tool quietly accepting a workspace `dispatch`
let workspaceProperty: Value = .object([
    "oneOf": .array([
        .object(["type": .string("null")]),
        .object([
            "type": .string("string"),
            "enum": .array([.string("provisioned")]),
        ]),
        .object([
            "type": .string("string"),
            "pattern": .string("^/"),
        ]),
    ]),
    "description": .string(
        "Null applies no directory action; \"provisioned\" asks cowork for "
        + "a fresh directory under its own root; an absolute path starts the "
        + "worker there. None is a sandbox or a claim about later locations."),
])

/// WHICH WORKER, and — the fact three tools failed to teach — WHICH MODEL.
///
/// Measured 2026-09-02: an agent that needed to name a model read `capabilities`,
/// read `catalogue`, sent a `model` argument, was refused for an undeclared key,
/// and asked a person. The answer was that the model is half of the backend id,
/// and nothing in front of it said so. It says so here, on the argument that
/// takes it, on every road that starts a dispatch.
func backendArgument(_ preamble: String = "") -> Value {
    .object([
    "type": .string("string"),
    "description": .string(
        preamble
        + "A configured backend, BY ID — and THE MODEL IS PART OF THE ID. There "
        + "is no `model` argument on this tool, and one is refused by name.\n\n"
        + "`row` is a configured row as it stands: `claude`, `codex`. "
        + "`row/model` names the model inside one — `omlx/Ornith-1.0-9B-4bit` "
        + "for an endpoint provider, `claude/opus` for a CLI agent whose row "
        + "declares `model_args`. Everything after the FIRST slash is the "
        + "model's own name, slashes and all.\n\n"
        + "An ENDPOINT PROVIDER is never named bare: `omlx` alone is refused "
        + "`dispatch.model_required`, because a provider row is a host and a "
        + "credential and has no model until you choose one. A CLI row runs at "
        + "its own default when you name none.\n\n"
        + "`backend_list` is every id this project may name, and each row says "
        + "`model: required` when it takes one and `model: not_declared` when "
        + "it does not. `backend_models` prints the model half exactly as it "
        + "must be spelled, so it can be pasted back here. `backend_prove` "
        + "establishes that a row can do the work rather than merely be "
        + "configured.\n\n"
        + "How hard the worker thinks is the separate `effort` argument and never "
        + "part of the id."),
    ])
}

let effortProperty: Value = .object([
    "type": .string("string"),
    "description": .string(
        "How hard the worker should think, when its row takes one — the "
        + "model's twin, and named the same way at dispatch rather than "
        + "baked into a row per pair.\n\n"
        + "THE WORDS ARE THE AGENT'S OWN and not cowork's: whatever the "
        + "underlying CLI or service accepts, which for most harnesses is "
        + "`low`, `medium` or `high`. The row decides where the value goes and "
        + "what the words are; cowork puts it there and reads none of it. No "
        + "tool lists the accepted words, because cowork does not know them — "
        + "`backend_list` says which rows exist, not what their efforts are "
        + "called.\n\n"
        + "Refused by name against a row that declares no `effort_args` "
        + "(`dispatch.effort_not_declared`), never dropped, so a caller who "
        + "chose an effort can never be given whatever the row was baked with. "
        + "A resumed dispatch inherits its predecessor's unless it names its "
        + "own."),
])

/// WHICH TOOL SERVERS this worker gets — the argument an agent reads when it is
/// deciding what its worker will be able to DO.
///
/// The description teaches by contrast, because the mistake a capable caller
/// makes here is the dangerous one: they know what an MCP server definition
/// looks like, and they reach for one. So the first thing it says is that this
/// takes names.
let toolServersProperty: Value = .object([
    "type": .string("array"),
    "items": .object([
        "oneOf": .array([
            .object(["type": .string("string")]),
            .object([
                "type": .string("object"),
                "properties": .object([
                    "name": .object([
                        "type": .string("string"),
                        "description": .string(
                            "The name of a server the owner declared in `[mcp.<name>]`."),
                    ]),
                    "env": .object([
                        "type": .string("object"),
                        "additionalProperties": .object(["type": .string("string")]),
                        "description": .string(
                            "Environment variables MERGED over the declaration's own for this "
                            + "dispatch alone: a key in both takes your value, a key only in "
                            + "the declaration survives, a key only here is added."),
                    ]),
                ]),
                "required": .array([.string("name")]),
                "additionalProperties": .bool(false),
            ]),
        ]),
    ]),
    "description": .string(
        "Extra MCP tool servers to give this worker, BY NAME — so one worker can "
        + "have Oracle and the next can have the Xcode bridge, chosen here the way "
        + "the model and the effort are, without a backend row per combination.\n\n"
        + "Each entry is EITHER a name — `\"oracle\"`, the server exactly as the "
        + "owner declared it — OR an object naming one and saying where THIS "
        + "dispatch wants it pointed: `{\"name\": \"oracle\", \"env\": "
        + "{\"ORACLE_ROOT_DIR\": \"/repos/your-project\", \"ORACLE_AGENT\": "
        + "\"your-name\"}}`. Both forms may appear in one list. The `env` may set "
        + "ANY environment variable the server takes, not only ones the "
        + "declaration already mentions, and it is merged OVER the declaration: "
        + "your value wins where they collide, the declaration's other keys "
        + "survive, and yours are added. It lasts one dispatch and never edits "
        + "the owner's file. That is how one `[mcp.oracle]` serves every project "
        + "on the machine.\n\n"
        + "NAMES ONLY, and they are the names in the owner's own configuration "
        + "(`[mcp.<name>]`). You cannot define a server here: `command` and "
        + "`args` sent to this argument are REFUSED BY NAME, not run and not "
        + "ignored. That is deliberate and it is not a limitation you should try "
        + "to work around — an argument that could define a server would let "
        + "anything able to dispatch, including something that has just read a "
        + "hostile file, run any program as this user. The `env` is not a way "
        + "round it: a key that decides what runs (`PATH`, `DYLD_*`, the shell "
        + "startup variables) and a credential-shaped key (`*_API_KEY`, and its "
        + "family — a secret would ride in a logged tool argument) are each "
        + "refused by name, exactly as they are in the owner's own file.\n\n"
        + "`dispatch_resume` declares no `tool_servers` of its own and INHERITS: "
        + "a continued dispatch is handed the same servers, pointed at the same "
        + "project, re-read from the owner's file as it stands then.\n\n"
        + "Say nothing and the worker gets whatever its backend row already has, "
        + "which is usually nothing. There is no default set and cowork never "
        + "picks one for you.\n\n"
        + "`backend_list` lists the servers this configuration declares and says "
        + "which rows can carry one. A name nobody declared is refused by name and "
        + "the refusal tells you which names exist, so a wrong guess costs one "
        + "call and never a silent worker with fewer tools than you asked for.\n\n"
        + "The worker gets the server LOADED and PERMITTED together. Handing a "
        + "harness a server it is not allowed to call is the failure this argument "
        + "exists to prevent: the tools are all listed, every call is blocked, and "
        + "it reads as the model being unhelpful."),
])

let interactiveProperty: Value = .object([
    "type": .string("boolean"),
    "description": .string(
        "Hold a conversation with the worker instead of giving it one "
        + "task. The dispatch stays alive between turns in "
        + "`awaiting_input`; answer it with `dispatch_reply`, naming the "
        + "turn `dispatch_status` says it awaits, and close it with "
        + "`dispatch_finish`. Refused by name for a backend whose row "
        + "selects no reviewed session driver."),
])

/// WHETHER THE WORKER OUTLIVES THIS SESSION, for one dispatch.
///
/// The most specific of the three layers that decide it: `[general] workers`
/// says what the machine does, a `[cli.<row>] workers` key says what one backend
/// does, and this says what one dispatch does. Omitting it is not `attached` —
/// it is "I did not ask", which lets the row and then the machine answer.
let workersProperty: Value = .object([
    "type": .string("string"),
    "enum": .array([.string("attached"), .string("detached")]),
    "description": .string(
        "Whether this worker dies with the cowork session that started it. "
        + "`attached` is the standing behaviour: the session holds the worker's "
        + "channels and the worker goes when the session does. `detached` gives "
        + "the worker its own session and writes its output straight into the "
        + "records store, so it SURVIVES this cowork and the next one over the "
        + "same records adopts it — resuming a worker still running, or settling "
        + "one that finished while nobody was watching. Omit this to take the "
        + "backend row's answer, and then the machine's. Refused by name for a "
        + "row that hands its worker a credential cowork resolved, and for an "
        + "interactive dispatch."),
])

/// WHAT THE DISPATCH IS FOR, in the words of whoever handed the work over.
///
/// Required on every road that starts a dispatch, and shared for the reason
/// `standing` is shared: three copies of a description are three chances to
/// disagree about what the argument means.
///
/// **The prose teaches by contrast and it specifies the CASE**, because every
/// version that only described the argument got something else back. A
/// description saying "five words, for the person watching" produced
/// `lane epic-lifecycle on card #273` — true, and meaningless to anybody who
/// was not in the room. One that gave lower-case examples produced lower-case
/// slugs, because an agent reads an example as a format. It is a TITLE, and a
/// title is written the way a person writes one.
let intentProperty: Value = .object([
    "type": .string("string"),
    "description": .string(
        "A short TITLE for this work, written for a person — not for you and "
        + "not for your board.\n\n"
        + "Someone is watching six of these at once, on a panel the width of a "
        + "phone. This line is the only thing there in human terms: the task "
        + "beside it is a brief nobody reads at a glance. So name what the work "
        + "will have CHANGED when it is done, the way you would say it out loud "
        + "to somebody who just walked in.\n\n"
        + "WRITE IT LIKE A TITLE. Sentence case — first letter capitalised, the "
        + "rest lower case unless it is a proper noun. Plain English words with "
        + "spaces between them. Never a slug, never all lower case, never "
        + "kebab-case or snake_case, no trailing full stop, no identifiers.\n\n"
        + "  yes  Fix the token refresh bug   no  chasing-the-token-bug\n"
        + "  yes  Brighten eyes in low light  no  lane epic-lifecycle on card #273\n"
        + "  yes  Close the milestone tickets no  implement rule 8 in placement.py\n\n"
        + "THE TEST: could somebody who has never seen your work read it and "
        + "know roughly what is happening? If it needs a ticket number, a branch "
        + "or worktree name, a file path, an identifier, a tool name, or a word "
        + "that only means something inside your own coordination, it is not the "
        + "title — those belong in `task`.\n\n"
        + "About five words. That is the size of the row rather than a "
        + "guideline: write something whole and short rather than the first five "
        + "words of a sentence. Refused when blank, and refused rather than "
        + "trimmed past 120 bytes — a title cut mid-thought tells the reader "
        + "there was more and not what it was. Cowork never writes one for you: "
        + "a title it derived from the task would change under the reader every "
        + "time something re-read it."),
])

/// Optional human labels that identify workers which belong together.
///
/// Tags are Cowork metadata, not a Sidecar feature: a board may render them,
/// but any caller can list, filter, or ignore them. The wording is deliberate
/// because the useful default is no tag; inventing an isolated label makes a
/// worker harder to group rather than easier.
let tagsProperty: Value = .object([
    "type": .string("array"),
    "items": .object(["type": .string("string")]),
    "description": .string(
        "Optional short human labels that group this worker with related workers. "
        + "Use no tags when there is no useful grouping. When there is, first read "
        + "`dispatch_tags` to reuse a label already in play, then use the SAME spelling on "
        + "every related worker. These labels do not change routing, priority, or "
        + "the task; they make a group recognisable.\n\n"
        + "WRITE PLAIN SENTENCE CASE: capitalise each word, using one short English word when it is enough; "
        + "two or three words only when that makes the group clearer. Prefer a "
        + "feature, a shared subtask, a Kanban ticket, or a small related-data "
        + "group. Do not manufacture a private slug, branch name, worktree name, "
        + "worker identifier, status, model name, or a restatement of the title.\n\n"
        + "  good  [\"Encounters\"]\n"
        + "  good  [\"Card #296\", \"Collision\"]  (a shared ticket and a useful micro-group)\n"
        + "  bad   [\"encounter-placement-wip\", \"worker-C6412AA1\"]  (a slug and an identifier)\n"
        + "  bad   [\"Running\", \"Codex Terra Xhigh\"]  (a state and a model)\n"
        + "  bad   [\"Encounters\", \"Encounter Work\", \"Fix Encounter\"]  (overlapping labels)\n\n"
        + "Prefer one tag. Two is good when two shared dimensions genuinely help; five is a strong ceiling. "
        + "Add more only for a concrete collaboration reason that cannot be expressed with fewer — never pad the list. "
        + "Keep every tag under 80 bytes, non-blank, and distinct within this worker. "
        + "Cowork preserves the labels exactly; it does not correct their case or "
        + "invent a group for you."),
])

/// The view a caller is asking Cowork to enumerate. Both `dispatch_list` and
/// `dispatch_tags`
/// need the same deliberate choice: crash recovery is wider than the current
/// host session, and neither is safe to silently assume.
let listingScopeProperty: Value = .object([
    "type": .string("string"),
    "enum": .array([.string("session"), .string("global")]),
    "description": .string(
        "Which dispatches to consider. `global` is every dispatch in the records "
        + "root, including work a cowork that has since died started — this is "
        + "the crash-recovery view. `session` is only what this host session's "
        + "coworks started, and it HIDES a dead predecessor's work. Required: "
        + "there is no default, because a default would hide records behind a "
        + "word nobody typed."),
])

let standingProperty: Value = .object([
    "type": .string("string"),
    "description": .string(
        "Instructions the worker should have in front of it on every "
        + "turn, not just the first. Carried verbatim: for a CLI backend "
        + "cowork writes them to a file of its own and points the worker "
        + "at it; for a model they ride in every request. Refused by name "
        + "for a backend with no mechanism cowork operates "
        + "(`cli.standing-not-wired`), for prose that instructs nothing "
        + "(`standing.empty`), and for prose over 64 KiB "
        + "(`standing.too-large`) — refused rather than trimmed, because "
        + "a rule cut in half is worse than an absent one."),
])

let teardownProperty: Value = .object([
    "type": .string("object"),
    "description": .string(
        "Declare how the provisioned directory is released once this "
        + "dispatch settles. `command` is your cleanup hook as an argv "
        + "array — run as data, never through a shell, from cowork's own "
        + "directory, with `{workspace}` substituted whole-element; "
        + "cowork's reclaim runs after it either way. `on` widens the "
        + "endings teardown runs on beyond the default `succeeded`; it "
        + "must include `succeeded` and may name each terminal state "
        + "once. Requires workspace \"provisioned\" — only a directory "
        + "cowork created is cowork's to remove."),
    "properties": .object([
        "command": .object([
            "type": .string("array"),
            "items": .object(["type": .string("string")]),
        ]),
        "on": .object([
            "type": .string("array"),
            "items": .object([
                "type": .string("string"),
                "enum": .array([.string("succeeded"), .string("failed"),
                                .string("cancelled"),
                                .string("needs_input"),
                                .string("blocked"),
                                .string("timed_out")]),
            ]),
        ]),
    ]),
    "required": .array([.string("command")]),
    "additionalProperties": .bool(false),
])

/// One tool's argument vocabulary, declared ONCE — the schema a caller reads
/// and the set its handler enforces are the same list.
///
/// ```
///   properties ──┬──► inputSchema     what tools/list advertises
///                └──► refusing(_:)    what the handler enforces
/// ```
///
/// ADR 016 clause 4's undeclared-key rule used to be hand-written thirteen
/// times, and each tool named its arguments TWICE — once in the schema and once
/// as a `declared` set some seven hundred lines away — with nothing checking the
/// two agreed. Two had already drifted: `status` and `cancel` advertised
/// `additionalProperties: false` and enforced nothing, so a caller could ask
/// `cancel` to `force` and be told the dispatch was cancelled without ever
/// learning no such argument exists. Thirteen copies is why two were missing.
///
/// **THE BOUNDARY IS THE TOOL, AND NEVER A FUNCTION TOOLS HAPPEN TO SHARE.**
/// A vocabulary attached below the boundary inherits the UNION of everything its
/// callers accept: `status`, `cancel` and `wait` all render through `reported`,
/// and `wait` legitimately carries `timeout_seconds`, so one check placed there
/// would admit a limit to two tools that honour none — and answer both with a
/// well-formed record, which is the silent degradation the clause exists to
/// forbid. That is measured, not feared: the check was put in `reported` once
/// and 294 tests went red. So this type is attached at each tool's own entry
struct ToolVocabulary {
    /// How a refusal names the arguments the tool does read.
    ///
    /// Every case DERIVES its wording from `properties`, and that is the point
    /// rather than an economy: a refusal carrying a hand-written list of eight
    /// keys is the same two-copies defect one layer up, and `list`'s prose is
    /// exactly where it would have reappeared.
    enum Phrasing {
        /// `a`, `b` and `c`
        case plain
        /// `a` and nothing else — a tool with one argument, saying so.
        case andNothingElse
        /// The leading arguments, then `and the filters` and the rest.
        case filtersAfter(Int)
        /// A role's own slots, then the dispatch choices every role shares.
        case declaredSlots([String])
    }

    let tool: String
    /// DECLARATION ORDER, and the order is load-bearing twice: a refusal names
    /// the arguments in the order the caller read them in the schema, and a
    /// Swift Dictionary has no order to offer — which is the same defect that
    /// made seven of the thirteen name an arbitrary stray key.
    let properties: [(name: String, schema: Value)]
    let required: [String]
    var phrasing: Phrasing = .plain
    /// Anything the refusal says after the key it named.
    var coda: String = ""

    var names: [String] { properties.map(\.name) }

    var inputSchema: Value {
        .object([
            "type": .string("object"),
            "properties": .object(Dictionary(uniqueKeysWithValues:
                properties.map { ($0.name, $0.schema) })),
            "required": .array(required.map { .string($0) }),
            // Declared here for every tool at once, so a schema that advertises
            // a closed vocabulary and a handler that enforces one can no longer
            // be separately true.
            "additionalProperties": .bool(false),
        ])
    }

    func serving(_ description: String) -> Tool {
        // The title, the hints, the picture and the OUTPUT SCHEMA all come
        // from `CoworkTool`, never from here: a second place to write any of
        // them is a second place for them to disagree with the name they belong
        // to.
        guard let known = CoworkTool(rawValue: tool) else {
            // A role tool, which has no entry in the core registry. It keeps
            // the name as its own title rather than gaining a sentence cowork
            // would have to invent from a template somebody else wrote — but
            // it ANSWERS in the shape every role tool answers in, which is one
            // dispatch's mint plus the template that composed it, so it
            // declares that.
            //
            // It is DRAWN, too, and drawn as a dispatch: a role is one
            // ordinary dispatch from a named template (ADR 013 clause 3), and a
            // tool list where some entries carry a picture and some do not is
            // worse than one where none does — a client renders what it is
            // given, so the undrawn tool reads as the odd one out rather than
            // as the one nobody drew.
            return Tool(name: tool, description: description,
                        inputSchema: inputSchema,
                        outputSchema: schema(CoworkTool.roleSchema),
                        icons: [drawn(CoworkTool.Family.dispatch.icon)])
        }
        return Tool(name: tool, title: known.title, description: description,
                    inputSchema: inputSchema,
                    annotations: .init(title: known.title,
                                       readOnlyHint: known.isReadOnly,
                                       destructiveHint: known.isDestructive,
                                       idempotentHint: known.isIdempotent,
                                       openWorldHint: known.isOpenWorld),
                    outputSchema: schema(known.outputSchema),
                    icons: [drawn(known.family.icon)])
    }

    /// The refusal, or nil when every key is one this tool declares.
    ///
    /// SORTED, so a call carrying two undeclared keys names the same one every
    /// time. Iterating the Dictionary named whichever key Swift's hashing put
    /// first, which made a refusal a caller could not reproduce.
    func refusing(_ arguments: [String: Value]) -> CallTool.Result? {
        guard let stray = arguments.keys.sorted().first(where: { !names.contains($0) })
        else { return nil }
        return failed("refused",
                      "\(tool) reads \(reads); `\(stray)` is not an argument it declares\(coda)")
    }

    private var reads: String {
        switch phrasing {
        case .plain:
            ToolVocabulary.english(names)
        case .andNothingElse:
            "\(ToolVocabulary.english(names)) and nothing else"
        case let .filtersAfter(count):
            names.prefix(count).map { "`\($0)`" }.joined(separator: ", ")
                + " and the filters " + ToolVocabulary.english(Array(names.dropFirst(count)))
        case let .declaredSlots(slots):
            "its declared slots — \(slots.sorted().joined(separator: ", ")) — and the "
                + "dispatch choices"
        }
    }

    /// `` `a` ``, `` `b` `` and `` `c` `` — the wording every refusal already used.
    static func english(_ names: [String]) -> String {
        let quoted = names.map { "`\($0)`" }
        guard let last = quoted.last else { return "nothing at all" }
        guard quoted.count > 1 else { return last }
        return quoted.dropLast().joined(separator: ", ") + " and " + last
    }
}

/// One role, as the tool it becomes (ADR 013 clauses 2, 3, 4 and 8).
///
/// ```
///   <declared slots>   the role's own, closed: no catch-all, no
///                      "extra instructions", no undeclared key accepted
///   backend            REQUIRED. the caller's, always — a role never
///   workspace          REQUIRED, nullable        chooses a worker
///   interactive        optional  ┐ ADR 016 clause 12: these are ARGUMENTS
///   standing           optional  │ to dispatch, follow_up and role tools,
///   teardown           optional  ┘ and never tools of their own
/// ```
///
/// The ORIGIN is in the description because clause 8 requires it: a caller
/// reading a tool list has to be able to tell a template their user installed
func roleVocabulary(_ role: Role) -> ToolVocabulary {
    var properties: [(name: String, schema: Value)] = [
        ("backend", backendArgument(
            "Yours to choose: this role composes a task and never selects a "
            + "worker. ")),
        ("workspace", workspaceProperty),
        ("intent", intentProperty),
        ("tags", tagsProperty),
        ("interactive", interactiveProperty),
        ("effort", effortProperty),
        // The caller's, always: a role composes a task and never chooses what
        // its worker can reach.
        ("tool_servers", toolServersProperty),
        ("teardown", teardownProperty),
    ]
    // OMITTED for a role that carries its own rules, so the tool list tells the
    // truth before the call rather than advertising an argument the call will
    // refuse. A caller who sends it anyway still meets a named refusal, and a
    // BETTER one — `role.standing-already-declared` runs ahead of the
    // undeclared-key gate and says why the argument is missing rather than
    // only that it is. `additionalProperties: false` is a client-side courtesy
    // and not a guarantee, but they should not have had to send it to find out.
    if role.standing == nil { properties.append(("standing", standingProperty)) }
    var required: [String] = ["backend", "workspace", "intent"]
    for slot in role.slots {
        properties.append((slot.name, .object([
            "type": .string("string"),
            "description": .string(slot.description),
        ])))
        if slot.required { required.append(slot.name) }
    }
    return ToolVocabulary(
        tool: role.tool, properties: properties, required: required,
        phrasing: .declaredSlots(role.slots.map(\.name)),
        coda: ". A role's slots are closed: there is no extra-instructions field")
}

func roleTool(_ role: Role) -> Tool {

    let origin = switch role.origin {
    case .global:
        "your own global configuration"
    case .project:
        "THIS PROJECT's own role directory — it arrived with the repository, and reaches "
            + "you only because your global configuration enables this project by name"
    }
    return roleVocabulary(role).serving("""
        \(role.description)

        A ROLE: one ordinary dispatch from a named template, out of \(origin). Cowork \
        substitutes your values into that template and dispatches the result — it does not \
        paraphrase, improve, summarise or add prose of its own, and the exact task it sent \
        comes back in the answer. You still choose the backend and the workspace.\
        \(role.standing == nil ? "" : """
         This role carries its own standing — rules its author wrote that the worker \
        has in front of it on EVERY turn, not just the first. They come back in the \
        answer for you to read, and because they are already in force this role takes \
        no `standing` of yours: two sets of every-turn rules can contradict each other, \
        and cowork refuses that rather than choosing between them.
        """) Digest \(role.digest).
        """)
}

/// The thirteen core tools' vocabularies — the ONE place each names its
/// arguments.
///
/// A tool added here is advertised and enforced by the same list, so the failure
/// that made this type necessary is no longer expressible: there is nowhere to
extension ToolVocabulary {
    static let dispatch = ToolVocabulary(
        tool: CoworkTool.start.name,
        properties: [
            ("task", .object([
                "type": .string("string"),
                "description": .string("The work to do."),
            ])),
            ("backend", backendArgument()),
            ("workspace", workspaceProperty),
            // DECLARED AND REQUIRED, beside the task it names. A dispatch
            // nobody labelled is work that shows up on a panel as an identifier
            // and a backend — true, and unrecognisable to the person it was
            // started for.
            ("intent", intentProperty),
            ("tags", tagsProperty),
            // DECLARED, so asking for a conversation is something a caller can
            // do rather than a key that is silently dropped. Optional, and
            // false by default: a one-shot dispatch is what saying nothing has
            // always meant.
            ("interactive", interactiveProperty),
            ("effort", effortProperty),
            // DECLARED, and optional. WHICH TOOL SERVERS, by name — chosen at
            // dispatch exactly as the model and the effort are, so one worker
            // runs with tool A and the next with tool B and no row is written
            // per combination. Omitting it is NO servers: there is no default
            // set and cowork invents none.
            ("tool_servers", toolServersProperty),
            // DECLARED, and optional. Prose the worker sees on every turn
            // rather than only the first — durable task rules meant to survive
            // its own context compaction. Cowork carries it and never reads it.
            ("standing", standingProperty),
            // DECLARED, and optional — omitting it means NO teardown, ever, and
            // the directory accumulating is your stated choice. ONE object: an
            // `on` list lives beside the command it governs, so a policy with
            // nothing to run is unrepresentable rather than refused.
            ("teardown", teardownProperty),
            // DECLARED, and optional. Omitting it is "I did not ask" rather
            // than "attached", which is what lets the row and the machine
            // answer — see `workersProperty`.
            ("workers", workersProperty),
        ],
        // ADR 016 clause 2: `workspace` is REQUIRED and may be null. Null has to
        // be asked for. Letting it be omitted would make the widest grant the
        // one you get by saying nothing.
        required: ["task", "backend", "workspace", "intent"])

    static let status = ToolVocabulary(
        tool: CoworkTool.status.name,
        properties: [
            ("id", identifierProperty),
            // DECLARED HERE AND ON NO OTHER TOOL.
            //
            // `wait`, `cancel` and `finish` render through the same `reported()`,
            // so they already carry the bounded head, its counts and the pointer
            // — and they do NOT gain this argument. `list`'s bounded preview is
            // an honest answer only while the exact text is behind ONE tool it
            // can name, and `wait` is polled hardest of the four. One schema
            // grows instead of four, and ADR 033 clause 6's test is met: a
            // question ABOUT a dispatch is an argument to a dispatch tool, never
            // a thirteenth tool.
            ("detail", .object([
                "type": .string("string"),
                "enum": .array(TaskDetail.allCases.map { .string($0.rawValue) }),
                "description": .string(
                    "How much of the task to send back. `status_only` "
                    + "is the default: a bounded head of the task, its "
                    + "exact character counts, and the call that "
                    + "fetches the rest. `with_full_task` adds the "
                    + "exact task, last, after everything cowork "
                    + "wrote. A spelling outside these two is refused "
                    + "rather than read as the default."),
            ])),
        ],
        required: ["id"])

    static let cancel = ToolVocabulary(
        tool: CoworkTool.cancel.name,
        properties: [("id", identifierProperty)],
        required: ["id"])

    static let list = ToolVocabulary(
        tool: CoworkTool.list.name,
        properties: [
            // The one REQUIRED argument, and a closed vocabulary of two.
            // Declared first because it is the one a caller must decide before
            // anything else about the call matters.
            ("scope", listingScopeProperty),
            ("cursor", .object([
                "type": .string("string"),
                "description": .string(
                    "A continuation from a previous page, exactly as "
                    + "it was given. A continuation resumes only the "
                    + "scope it was minted under."),
            ])),
            ("max_rows", .object([
                "type": .string("integer"),
                "description": .string(
                    "The most rows one page may carry. At least 1; "
                    + "the page byte budget applies regardless."),
            ])),
            // The six filter predicates (the 2026-08-05 list-filtering design,
            // v4). All optional, and they AND together; a filter matching
            // nothing is an honest empty page, not an error. They come after the
            // three above and the refusal says "and the filters" for that
            // reason — the count below is the boundary, and it is read from this
            // list rather than written out a second time.
            ("id", .object([
                "type": .string("string"),
                "description": .string(
                    "Only the dispatch with exactly this identifier."),
            ])),
            ("state", .object([
                "type": .string("string"),
                "description": .string(
                    "Only dispatches in exactly this lifecycle "
                    + "state. The vocabulary is closed; a spelling "
                    + "outside it is refused."),
            ])),
            ("backend", .object([
                "type": .string("string"),
                "description": .string(
                    "Only dispatches recorded under exactly this "
                    + "backend name — today's, or one a retired "
                    + "configuration named."),
            ])),
            ("task", .object([
                "type": .string("string"),
                "description": .string(
                    "Only dispatches whose RAW task contains these "
                    + "words, case-insensitively under a pinned "
                    + "Unicode profile — never the escaped rendering."),
            ])),
            ("workspace", .object([
                // Null is a VALUE here, exactly as `dispatch` declares it: it
                // means only records where no directory action was applied.
                // Omitting the key restricts nothing.
                "type": .array([.string("string"), .string("null")]),
                "description": .string(
                    "Only dispatches started in exactly this "
                    + "directory, compared against the recorded "
                    + "path's bytes — or null for only those where "
                    + "no directory action was applied."),
            ])),
            ("tag", .object([
                "type": .string("string"),
                "description": .string(
                    "Only workers carrying exactly this tag. Tag matching "
                    + "uses the recorded UTF-8 bytes: it does not fold case, "
                    + "normalise spelling, or search the task. First call "
                    + "`dispatch_tags` to reuse the grouping label already in play."),
            ])),
        ],
        // `scope` and nothing else. A caller holding no identifier is still
        // exactly who calls `list` — what it must hold is a decision about which
        // view it wants, because neither view is safe to assume on its behalf.
        required: ["scope"],
        phrasing: .filtersAfter(3))

    static let tags = ToolVocabulary(
        tool: CoworkTool.tags.name,
        properties: [
            ("scope", listingScopeProperty),
            ("cursor", .object([
                "type": .string("string"),
                "description": .string(
                    "A continuation from a previous `dispatch_tags` page, exactly as it "
                    + "was given. "
                    + "It resumes only the scope it was minted under."),
            ])),
            ("max_rows", .object([
                "type": .string("integer"),
                "description": .string(
                    "The most distinct tags one page may carry. At least 1; "
                    + "the page byte budget applies regardless."),
            ])),
        ],
        required: ["scope"])

    static let capabilities = ToolVocabulary(
        tool: CoworkTool.backends.name,
        properties: [
            ("backend", .object([
                "type": .string("string"),
                "description": .string(
                    "Narrow the answer to one configured backend, by "
                    + "name. The vocabulary is closed: a name outside "
                    + "this snapshot is refused rather than answered "
                    + "with nothing."),
            ])),
        ],
        // Nothing required: a caller that has to CHOOSE a backend is exactly who
        // calls this, and it holds no name yet.
        required: [],
        phrasing: .andNothingElse)

    static let catalogue = ToolVocabulary(
        tool: CoworkTool.models.name,
        properties: [
            ("backend", .object([
                "type": .string("string"),
                "description": .string(
                    "Narrow the answer to one configured backend, by "
                    + "name — and narrow the CONTACT with it: one "
                    + "backend means one credential resolved and one "
                    + "connection opened, never all of them."),
            ])),
        ],
        required: [],
        phrasing: .andNothingElse)

    static let hands = ToolVocabulary(
        tool: CoworkTool.prove.name,
        properties: [
            ("backend", .object([
                "type": .string("string"),
                "description": .string(
                    "The one configured backend to probe, by name. "
                    + "Required: this tool never probes every row. "
                    + "A name outside the configuration snapshot is "
                    + "refused rather than answered with nothing."),
            ])),
        ],
        required: ["backend"],
        phrasing: .andNothingElse)

    static let wait = ToolVocabulary(
        tool: CoworkTool.wait.name,
        properties: [
            ("id", identifierProperty),
            ("timeout_seconds", .object([
                "type": .string("number"),
                "description": .string(
                    "How long to hold this call. The dispatch is unaffected."),
            ])),
        ],
        // Only the identifier. A caller that says nothing about a limit gets the
        // standing one rather than an unbounded hold, because a wait with no end
        // is a caller cowork has taken hostage.
        required: ["id"])

    static let reply = ToolVocabulary(
        tool: CoworkTool.reply.name,
        properties: [
            ("id", identifierProperty),
            ("expected_turn_id", .object([
                "type": .string("integer"),
                "description": .string(
                    "The turn this answers, exactly as `dispatch_status` or "
                    + "`dispatch_wait` reported it. The initial task is turn 1; "
                    + "there is no absent, zero, wildcard or latest turn. Give "
                    + "this OR `answers_question`, never both and never "
                    + "neither."),
            ])),
            // THE OTHER THING A REPLY CAN BE ANSWERING, and it is not a turn.
            //
            // A worker that called `ask_parent` has stopped where it stands
            // with its context intact and the dispatch still `running`. It has
            // no conversation, no driver and no turn — so naming its question
            // under `expected_turn_id` would put two different counters under
            // one key, and the acknowledgement would report a turn that does
            // not exist.
            //
            // It is an argument on THIS tool rather than a fourteenth tool,
            // which is the ruling `status`'s `detail` already made and
            // `ToolSchemas` states in as many words. Answering a question is
            // replying to a dispatch: one verb, one tool, and the thing being
            // answered named exactly.
            ("answers_question", .object([
                "type": .string("integer"),
                "description": .string(
                    "The question this answers, exactly as `dispatch_status` or "
                    + "`dispatch_wait` reported it under `worker-question-id`. "
                    + "For a worker that stopped on `ask_parent` and is waiting "
                    + "for you; there is no absent, zero, wildcard or latest "
                    + "question. Give this OR `expected_turn_id`, never both "
                    + "and never neither."),
            ])),
            ("message", .object([
                "type": .string("string"),
                "description": .string(
                    "What to say next. It reaches the worker exactly as "
                    + "written — a reply is handed to a worker, never "
                    + "displayed, so nothing about it is escaped."),
            ])),
        ],
        // The identifier and the message REQUIRED, and EXACTLY ONE of the two
        // things a reply can be answering — enforced in the handler, because a
        // JSON Schema `oneOf` is a shape this vocabulary does not carry and a
        // half-stated rule is worse than one stated only where it is applied.
        //
        // Neither is optional in the sense that matters. State gating is not
        // enough: a delayed request naming nothing would pass the state check
        // and land in a conversation that had moved on, or answer a question
        // the caller never saw. What changed is only that there are now two
        // things a reply may name, not that it may name none.
        required: ["id", "message"])

    static let finish = ToolVocabulary(
        tool: CoworkTool.finish.name,
        properties: [
            ("id", identifierProperty),
            ("expected_turn_id", .object([
                "type": .string("integer"),
                "description": .string(
                    "The turn the session awaits. A delayed finish that named "
                    + "no turn would close a later conversation turn than the "
                    + "caller ever saw."),
            ])),
        ],
        required: ["id", "expected_turn_id"])

    static let output = ToolVocabulary(
        tool: CoworkTool.output.name,
        properties: [
            ("id", identifierProperty),
            ("source", .object([
                "type": .string("string"),
                "description": .string(
                    "Which channel: `stdout` or `stderr`. There is no merged "
                    + "view — cowork observed no ordering across two "
                    + "descriptors, so offering one would invent an "
                    + "interleaving nobody saw."),
            ])),
            ("cursor", .object([
                "type": .string("string"),
                "description": .string(
                    "A continuation from a previous page, exactly as it was "
                    + "given. It names its own generation, so a resume after "
                    + "that generation is gone reports the loss."),
            ])),
            ("max_bytes", .object([
                "type": .string("integer"),
                "description": .string(
                    "The most raw bytes one page may carry, before encoding."),
            ])),
            ("view", .object([
                "type": .string("string"),
                "description": .string(
                    "`bytes` for the base64 payload, or `text` for a lossy "
                    + "rendering that says so."),
            ])),
        ],
        // The channel is REQUIRED for the reason `workspace` is on `dispatch`: a
        // default here would be cowork choosing which half of an answer the
        // caller meant.
        required: ["id", "source"])

    static let resume = ToolVocabulary(
        tool: CoworkTool.resume.name,
        properties: [
            ("id", .object([
                "type": .string("string"),
                "description": .string("The dispatch to continue."),
            ])),
            ("task", .object([
                "type": .string("string"),
                "description": .string(
                    "The NEW work. It is never inherited: a follow-up that repeated "
                    + "the predecessor's task would be asking for the work twice."),
            ])),
            // DECLARED, and optional — ADR 025 clause 8 names this tool (as
            // `follow_up`, its name before ADR 031 clause 2) beside `dispatch`
            // and the role tools. It is SUPPLIED rather than inherited: the
            // predecessor's rules do not cross the boundary on their own,
            // because a rule that survived a dispatch silently is a rule nobody
            // chose.
            // REQUIRED, exactly as on `dispatch`: a resumed dispatch is a NEW
            // one and shows up beside the others, so it says what IT is for.
            // Inheriting the predecessor's would put the old work's label on new
            // work — which is the one thing a label must never do.
            ("intent", intentProperty),
            ("tags", tagsProperty),
            ("standing", standingProperty),
            // DECLARED, so resuming across a change the caller has looked at is
            // something they can do rather than a key that is silently dropped —
            // and an OBJECT rather than a boolean, because a boolean establishes
            // only that somebody sent `true`.
            ("acknowledge_changed_backend", .object([
                "type": .string("object"),
                "description": .string(
                    "The transition a `follow_up.backend_changed` refusal published, "
                    + "named back in full: `predecessor`, `predecessor_fingerprint` "
                    + "and `current_fingerprint`. Cowork re-derives both fingerprints "
                    + "at launch and refuses again, with the new diff, unless all "
                    + "three still match. An acknowledged change buys the launch and "
                    + "never the witness: the dispatch and every descendant report "
                    + "`continuation-witness: unproven` for ever."),
                "properties": .object([
                    "predecessor": .object(["type": .string("string")]),
                    "predecessor_fingerprint": .object(["type": .string("string")]),
                    "current_fingerprint": .object(["type": .string("string")]),
                ]),
                "required": .array([.string("predecessor"),
                                    .string("predecessor_fingerprint"),
                                    .string("current_fingerprint")]),
                "additionalProperties": .bool(false),
            ])),
        ],
        // The acknowledgement is OPTIONAL because it is the answer to a refusal
        // that has not happened yet.
        required: ["id", "task", "intent"])
}

/// The one argument five tools share, written ONCE for the same reason the
/// dispatch choices are.
let identifierProperty: Value = .object([
    "type": .string("string"),
    "description": .string("A dispatch identifier."),
])

func failed(_ kind: String, _ message: String) -> CallTool.Result {
    // NO STRUCTURED CONTENT, deliberately. A refusal is not an instance of the
    // tool's output schema — a client validating one against it would reject
    // cowork's own message — and the two words a caller branches on, `refused`
    // and `fault`, are already carried where they always were.
    CallTool.Result(content: [.text(text: "\(kind): \(message)",
                                    annotations: nil, _meta: nil)], isError: true)
}

/// One answer, both ways: the text a person reads, and the same value as data.
///
/// The two cannot come apart, because they are two views of ONE `Answer` that
/// CoworkKit built. Nothing here re-derives anything — this file joins and
/// converts, exactly as it always has.
func succeeded(_ answer: Answer) -> CallTool.Result {
    // The optional is spelled out because the SDK carries two initialisers here
    // — one taking a `Value?` and one taking anything `Codable` and encoding it
    // — and a bare `Value` picks the throwing generic. This is the one that
    // hands the value across as it stands.
    let structured: Value? = value(answer.structured)
    return CallTool.Result(content: [.text(text: answer.text,
                                           annotations: nil, _meta: nil)],
                           structuredContent: structured,
                           isError: false)
}

/// CoworkKit's value tree as the SDK's.
///
/// Total and mechanical, which is what makes it safe to have at all: there is
/// no branch here that could decide anything, so nothing in this conversion can
/// disagree with the answer it converts. `CoworkKit` cannot import MCP — what
/// the tools mean lives there and the transport lives here — so the crossing
/// happens once, in five lines.
func value(_ answer: AnswerValue) -> Value {
    switch answer {
    case let .string(text): .string(text)
    case let .number(number): .int(number)
    case let .boolean(state): .bool(state)
    case let .list(values): .array(values.map(value))
    case let .object(members):
        .object(Dictionary(members.map { ($0.key, value($0.value)) },
                           uniquingKeysWith: { _, last in last }))
    }
}

/// A schema as the SDK carries one. The same conversion, so a tool's declared
/// shape and its answers are serialised by one function.
func schema(_ schema: AnswerSchema) -> Value { value(schema.document) }

/// The lines every tool that can return while its dispatch is still live puts
/// FIRST — the directive, and the dispatch it is about.
///

/// How long `wait` holds when the caller named no limit.
///
/// A number rather than no limit at all: a caller that said nothing has not
/// asked to be held for the worker's whole life, and the ceiling a dispatch
/// runs under is measured in hours (ADR 019 clause 7).
let standingWait = Duration.seconds(60)
/// The dispatch choices a caller makes, whichever tool they made them through.
///
/// ADR 013 clause 3: a role tool "still requires the dispatch choices", and
/// they are "governed by the core `dispatch` contract". ONE reader is how that
/// is guaranteed rather than asserted — a second copy would be a role tool able
/// to accept a workspace `dispatch` refuses, and the divergence would look like
/// a role feature rather than a bug.
struct DispatchChoices {
    let backend: String
    let workspace: Workspace
    let interactive: Bool
    /// How hard the worker should think. Read here beside every other choice,
    /// for the reason the comment above gives: one reader, so `dispatch` and
    /// every role tool cannot come to differ about what an absent key means.
    let effort: String?
    /// WHICH TOOL SERVERS, by name. Read here beside every other choice, for the
    /// reason the comment above gives: one reader, so `dispatch` and every role
    /// tool cannot come to differ about what an absent key means.
    let toolServers: [ToolServerRequest]
    let standing: String?
    let teardown: TeardownRequest?
    /// What the caller said this dispatch is for. Read here rather than beside
    /// the task for the reason every other choice is read here: `dispatch` and
    /// every role tool take it, and a second reader is a second opinion about
    /// what an absent key means.
    let intent: String
    /// Whether this dispatch's worker outlives the session, when the caller
    /// said. `nil` is a caller who did not ask — the row answers next, and the
    /// machine behind it.
    let workers: WorkerAttachment?
    /// Caller-chosen labels that group this worker with related work.
    let tags: [String]
}

/// The choices, or the refusal that says which one was wrong. The refusal names
/// the TOOL the caller used, because a caller who read `role_review`'s schema
/// should not be sent to `dispatch`'s documentation to understand a message
/// about their own call.
enum Chosen {
    case choices(DispatchChoices)
    case refused(CallTool.Result)
}

/// The caller's standing prose, or the refusal that says how it was sent wrong.
enum StandingRead {
    case prose(String?)
    case refused(CallTool.Result)
}

enum TagsRead {
    case tags([String])
    case refused(CallTool.Result)
}

/// Read the optional worker tags identically on every road that creates a
/// dispatch. Cowork preserves spelling rather than trying to police prose; it
/// only refuses shapes that cannot describe a useful tag at all.
func workerTags(in arguments: [String: Value], for tool: String) -> TagsRead {
    switch arguments["tags"] {
    case .none:
        return .tags([])
    case let .array(values)?:
        var tags: [String] = []
        for value in values {
            guard case let .string(tag) = value else {
                return .refused(failed("refused",
                                       "\(tool) needs tags as an array of strings"))
            }
            guard tag.utf8.count <= 80 else {
                return .refused(failed("refused",
                                       "\(tool) has a tag of \(tag.utf8.count) bytes; tags are short "
                                       + "grouping labels and each is limited to 80 bytes"))
            }
            guard !tag.contains("\u{0}"),
                  !tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .refused(failed("refused",
                                       "\(tool) has a blank tag; omit tags when no grouping helps"))
            }
            guard !tags.contains(where: { $0.utf8.elementsEqual(tag.utf8) }) else {
                return .refused(failed("refused",
                                       "\(tool) names tag \(tag.debugDescription) twice; one spelling "
                                       + "already groups this worker"))
            }
            tags.append(tag)
        }
        return .tags(tags)
    default:
        return .refused(failed("refused", "\(tool) needs tags as an array of strings, or not at all"))
    }
}

/// `standing`, read the SAME way on every road that takes it (ADR 025 clause 8:
/// `dispatch`, `resume` — `follow_up` under its earlier name — and role tools).
///
/// Its own function rather than three copies, for the reason `chosen` exists:
/// a second reader is a second opinion about what an absent key means, and this
/// is the one argument where absence and emptiness are deliberately different
/// answers.
///
/// Present as a string, or absent. Absent and empty are NOT the same: saying
/// nothing is a dispatch with no standing rules, and an empty string is prose
/// that instructs nothing — which CoworkKit refuses by name. Reading one as the
/// other here would decide, in the transport, that a caller who sent nothing
/// meant to send something.
func standingProse(in arguments: [String: Value], for tool: String) -> StandingRead {
    switch arguments["standing"] {
    case let .string(prose)?: .prose(prose)
    case .none: .prose(nil)
    default:
        .refused(failed("refused", "\(tool) needs standing as a string, or not at all"))
    }
}

/// One `tool_servers` entry, or the refusal that says how it was sent wrong.
enum ToolServerRead {
    case request(ToolServerRequest)
    case refused(CallTool.Result)
}

/// The keys an OBJECT entry may hold. Closed, and the two that are missing are
/// missing on purpose rather than not yet implemented.
private let toolServerEntryKeys: Set<String> = ["name", "env"]

/// Read one entry of `tool_servers`: a bare NAME, or an object naming a declared
/// server and saying where this dispatch wants it pointed.
///
/// **`command` and `args` are refused BY NAME, never ignored.** A key silently
/// dropped is a caller who believes they configured something; and this
/// particular caller believes they defined a server, which is the one thing a
/// dispatch may never do. So the refusal says so in those words, rather than
/// listing accepted keys and leaving the reader to infer that their definition
/// was thrown away and the rest of the call ran anyway.
func toolServerRequest(from value: Value, for tool: String) -> ToolServerRead {
    func blank(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    switch value {
    case let .string(name):
        guard !blank(name).isEmpty else {
            return .refused(failed("refused",
                                   "\(tool) has a blank tool server name; omit tool_servers "
                                   + "when the worker needs none"))
        }
        return .request(ToolServerRequest(name: blank(name)))
    case let .object(entry):
        if let defining = ["command", "args"].first(where: { entry[$0] != nil }) {
            return .refused(failed("refused",
                                   "\(tool) sent `\(defining)` in a tool_servers entry, and a "
                                   + "dispatch NAMES a server rather than defining one. The "
                                   + "command and the arguments live only in the owner's own "
                                   + "`[mcp.<name>]` table; an argument that could set them "
                                   + "would let anything able to dispatch run any program as "
                                   + "this user. Send {\"name\": \"…\"} and, if this work needs "
                                   + "the server pointed somewhere, an `env`"))
        }
        if let stray = entry.keys.sorted().first(where: { !toolServerEntryKeys.contains($0) }) {
            return .refused(failed("refused",
                                   "\(tool) sent `\(stray)` in a tool_servers entry, which "
                                   + "carries `name` and `env` and nothing else"))
        }
        guard case let .string(name)? = entry["name"] else {
            return .refused(failed("refused",
                                   "\(tool) sent a tool_servers entry with no `name`. Every "
                                   + "entry names a server your configuration declares — as a "
                                   + "bare string, or as {\"name\": \"oracle\", \"env\": {…}}"))
        }
        // The SAME message the bare-string form gets, because it is the same
        // mistake: a caller who sent nothing where a name goes is told one thing
        // however they spelled the entry.
        guard !blank(name).isEmpty else {
            return .refused(failed("refused",
                                   "\(tool) has a blank tool server name; omit tool_servers "
                                   + "when the worker needs none"))
        }
        var environment: [String: String] = [:]
        switch entry["env"] {
        case .none: break
        case let .object(declared)?:
            for key in declared.keys.sorted() {
                guard case let .string(text)? = declared[key] else {
                    return .refused(failed("refused",
                                           "\(tool) sent `\(key)` in a tool_servers entry's `env` "
                                           + "as something other than a string; an environment is "
                                           + "strings to strings"))
                }
                environment[key] = text
            }
        default:
            return .refused(failed("refused",
                                   "\(tool) needs a tool_servers entry's `env` as an object of "
                                   + "environment variables to values, or not at all"))
        }
        return .request(ToolServerRequest(name: blank(name), environment: environment))
    default:
        return .refused(failed("refused",
                               "\(tool) needs each tool_servers entry as the NAME of a server "
                               + "your configuration declares, or as an object naming one — "
                               + "{\"name\": \"oracle\", \"env\": {\"ORACLE_ROOT_DIR\": \"…\"}}"))
    }
}

/// THE ONE UNDECLARED KEY THAT GETS ITS OWN ANSWER, ahead of the generic gate.
///
/// The stray-key refusal is already good — it names the argument and lists the
/// ones the tool does read — but it is a list, and a caller sending `model` is
/// not looking for a list. It is looking for where a model goes, and the answer
/// is somewhere the list does not mention: inside another argument's VALUE.
///
/// Measured 2026-09-02, and it is the whole reason this lane exists: an agent
/// read `capabilities`, read `catalogue`, sent `model`, was told `model` is not
/// an argument `dispatch` declares, and asked a person. Every one of those four
/// steps was cowork behaving as designed. So this arm exists on the same
/// principle as `role.standing-already-declared`: where a wrong call has one
/// overwhelmingly likely right answer, the refusal says it rather than leaving
/// the caller to infer it from a schema.
func misplacedModelRefusal(_ arguments: [String: Value], for tool: String)
    -> CallTool.Result? {
    guard let named = arguments["model"] else { return nil }
    let spelling: String
    if case let .string(model) = named,
       case let .string(backend)? = arguments["backend"] {
        spelling = " Here that is `\"backend\": \"\(backend)/\(model)\"`."
    } else {
        spelling = ""
    }
    return failed("refused",
                  "dispatch.model_is_part_of_the_backend: \(tool) declares no `model` "
                  + "argument, because a model is not chosen separately from the worker "
                  + "that runs it. Name it inside `backend`, as `row/model`.\(spelling) "
                  + "`\(CoworkTool.models.name)` prints every endpoint's model ids exactly "
                  + "as they must be spelled, and `\(CoworkTool.backends.name)` lists every "
                  + "backend id this project may name")
}

enum ExpectedTurn {
    case named(Int)
    case refused(CallTool.Result)
}

func expectedTurn(_ arguments: [String: Value], _ tool: String) -> ExpectedTurn {
    switch arguments["expected_turn_id"] {
    case let .int(turn)?:
        return .named(turn)
    case .none:
        return .refused(failed("refused",
                               "\(tool) needs an expected_turn_id, as an integer: the turn "
                               + "`status` says this session awaits"))
    case let .string(word)?:
        // Named as MALFORMED and never resolved. Every one of `latest`,
        // `current`, `any` and `*` is a shortcut whose whole appeal is saving
        // the caller from knowing which turn they are answering, which is the
        // ambiguity the expected turn exists to remove.
        return .refused(failed("refused", TurnRefusal.malformedTurn(word).message))
    default:
        // A boolean, an object, a list. Present and not an integer, which is
        // the same fault as a word and gets the same name.
        return .refused(failed("refused",
                               TurnRefusal.malformedTurn("a value that is not a number").message))
    }
}

/// The refusal or fault a conversation tool owes for an identifier it cannot
/// act on, or `nil` when the dispatch is there.
///
/// Asked before any conversation rule, so a caller holding an identifier nobody
/// minted reads that rather than a refusal about a turn of a conversation that
/// does not exist.
///
/// **Three answers and never two.** "This never happened" and "cowork cannot
/// tell you what happened" are different statements and only one of them is
/// true — the store's own decoder calls that distinction the whole product. A
/// `try?` collapsed them, so a record that demonstrably exists and cannot be
/// read came back as one nobody ever minted, sending whoever read it after a
/// lost identifier instead of a damaged record.
///
/// Unreadable is a FAULT and not a refusal: the caller's request was fine and
/// cowork could not do its part, which is the line every other tool in this
/// file already draws (ADR 016 clause 10).
let detailSpellingBytes = 64

/// `status` at its own boundary: its declared vocabulary, refused by name, its
/// one closed-value argument decided, and then the shared rendering every reader
/// of a record uses.
///
/// **The value check is HERE and not in `reported()`,** which is the same ruling
/// `main.swift`'s closed-schema check already lives by: a check attached below
/// the boundary inherits the union of what every caller accepts, and `reported`
/// is shared with `wait`, `cancel` and `finish`. Putting one there once turned
/// 294 tests red. `detail` is `status`'s argument, so it is decided at `status`'s
/// own entry point.
/// The most bytes of a scope spelling a refusal will quote back.
///
/// `session` is seven and `global` is six, so this only exists so a refusal
/// never carries a payload back into the caller's log — the same discipline
/// `ListFilter`'s state bound is there for.
let scopeSpellingBytes = 64

enum ListingScopeRead {
    case scope(String?)
    case refused(CallTool.Result)
}

/// The scope choice is a shared Cowork boundary, not a detail of rows versus
/// tags. Keeping its parser here means the two catalogue tools cannot quietly
/// disagree about which workers `session` hides.
