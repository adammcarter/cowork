import Foundation

/// THE NAME OF EVERY TOOL COWORK SERVES, in the one place both layers read.
///
/// ```
///   dispatch_*   the work: start it, steer it, watch it, read it back
///   backend_*    what can do the work: which rows, which models, which prove out
/// ```
///
/// **The families are the discovery mechanism**, and they were bought with a
/// measured failure. The thirteen tools used to be thirteen bare words —
/// `dispatch`, `status`, `hands`, `catalogue` — and on 2026-09-02 an agent that
/// needed to name a model read `capabilities`, read `catalogue`, guessed a
/// `model` argument, was refused, and asked a human. Three tools were in front
/// of it and no name told it which one answered its question. A prefix that
/// groups and a verb that says what happens are what a caller scanning a list
/// has instead of thirteen unrelated words.
///
/// **In CoworkKit rather than in the transport, because CoworkKit NAMES CALLS.**
/// `DispatchStatus.nextCall` mints the `next:` directive a live dispatch carries
/// — `{"tool":"dispatch_wait",…}` — and the monitor's terminal block mints
/// another. A tool renamed in `main.swift` alone would leave both of those
/// directing callers to tools that do not exist, which is the worst version of
/// this defect: not a tool you cannot find, but a tool cowork itself told you to
/// call.
///
/// No core tool begins with `role_` or `project_role_`, so a role template can
/// still shadow none of these (ADR 013 clause 2) — and now no role tool can be
/// mistaken for a core one either, because every core tool carries its family.
public enum CoworkTool: String, CaseIterable, Sendable {
    // The work, from the caller's side.
    case start = "dispatch_start"
    case resume = "dispatch_resume"
    case reply = "dispatch_reply"
    case finish = "dispatch_finish"
    case cancel = "dispatch_cancel"
    case status = "dispatch_status"
    case wait = "dispatch_wait"
    case output = "dispatch_output"
    case list = "dispatch_list"
    case tags = "dispatch_tags"
    // What can do the work.
    case backends = "backend_list"
    case models = "backend_models"
    case prove = "backend_prove"

    /// The served name, as a caller types it.
    public var name: String { rawValue }

    /// What a PERSON reads in a tool list, where the name is what a caller
    /// types.
    ///
    /// MCP carries both and cowork carried only the name, so a client that
    /// renders the human one had nothing to render and fell back to printing
    /// `dispatch_start`. Beside it in the same list, a server that sets its
    /// titles reads as sentences — "Ask a provider", "Did this send land?" —
    /// and that difference is the whole of why one list is scannable and the
    /// other is not.
    ///
    /// A title is what the tool DOES, in the words somebody would use out
    /// loud. It is not the name with its underscores removed, and it is not a
    /// restatement of the description's first line.
    public var title: String {
        switch self {
        case .start: "Start a worker on a task"
        case .resume: "Continue a worker that has finished"
        case .reply: "Answer a worker that is waiting"
        case .finish: "End a conversation with a worker"
        case .cancel: "Stop a worker now"
        case .status: "How is one worker doing?"
        case .wait: "Wait for a worker to reach an ending"
        case .output: "Read what a worker wrote"
        case .list: "Which workers are there?"
        case .tags: "Which labels are workers grouped under?"
        case .backends: "Which backends can do work?"
        case .models: "Which models and efforts does a backend take?"
        case .prove: "Prove a backend can really do work"
        }
    }

    /// Whether the tool only READS. A caller may repeat one freely and nothing
    /// it did needs undoing.
    ///
    /// The spec calls every one of these a HINT: a client must not decide what
    /// is safe from them. They are here so a person scanning a list can see
    /// which entries change something, which is the same job the title does.
    public var isReadOnly: Bool {
        switch self {
        case .status, .wait, .output, .list, .tags, .backends, .models: true
        case .start, .resume, .reply, .finish, .cancel, .prove: false
        }
    }

    /// Whether the tool reaches BEYOND cowork's own records — spawning a
    /// program, or opening a connection to something on a network.
    ///
    /// The two ASK tools are open-world AND read-only, and that pair is not a
    /// contradiction: they contact an endpoint or run a program to find out
    /// what it offers, and change nothing at either end.
    public var isOpenWorld: Bool {
        switch self {
        case .status, .wait, .output, .list, .tags: false
        case .start, .resume, .reply, .finish, .cancel, .backends, .models, .prove: true
        }
    }

    /// Whether the tool may destroy work in progress.
    ///
    /// ONE tool, and stated narrowly. `dispatch_cancel` stops a worker that is
    /// running, and whatever it had not finished is gone. `dispatch_finish`
    /// closes a conversation whose turn already ended, which destroys nothing —
    /// calling it destructive would teach a caller to fear the ordinary way to
    /// end a session.
    public var isDestructive: Bool { self == .cancel }

    /// Which of the two jobs this tool does.
    ///
    /// The prefix already says it, and this is the same fact as a value rather
    /// than as a string somebody has to slice. It exists because the ICON is
    /// per family and not per tool: thirteen drawings would be decoration, and
    /// what a person scanning a list needs is to see two jobs.
    ///
    /// Derived from the case rather than from the name's prefix, so a tool
    /// added in the wrong family is a compile error here rather than a picture
    /// that quietly disagrees with the word beside it.
    public var family: Family {
        switch self {
        case .start, .resume, .reply, .finish, .cancel, .status, .wait, .output, .list, .tags:
            .dispatch
        case .backends, .models, .prove:
            .backend
        }
    }

    /// The two families, and the picture each one is drawn as.
    public enum Family: String, CaseIterable, Sendable {
        /// The work: start it, steer it, watch it, read it back.
        case dispatch
        /// What can do the work: which rows, which models, which prove out.
        case backend

        /// What a client renders beside every tool in this family.
        public var icon: ToolIcon {
            ToolIcon(drawing: drawing)
        }

        /// The SVG itself, written out rather than assembled, so what a client
        /// renders is what a person reading this file sees.
        private var drawing: String {
            switch self {
            // A bar and an arrow leaving it: cowork, and one piece of work sent
            // out. The vertical stroke is what stops it reading as a bare "next"
            // chevron, which is what a client's own affordances already look
            // like.
            case .dispatch:
                """
                <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" \
                stroke="#8A8A8E" stroke-width="2" stroke-linecap="round" \
                stroke-linejoin="round"><path d="M4 4v16"/><path d="M9 12h11"/>\
                <path d="M15 7l5 5-5 5"/></svg>
                """
            // Two stacked rows with a light on each: things that can do work,
            // rather than the work. It is deliberately nothing like the arrow —
            // the pair has to be told apart at the size a tool list renders,
            // which is smaller than either of them was drawn at.
            case .backend:
                """
                <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" \
                stroke="#8A8A8E" stroke-width="2" stroke-linecap="round" \
                stroke-linejoin="round"><rect x="3" y="4" width="18" height="6" rx="1.5"/>\
                <rect x="3" y="14" width="18" height="6" rx="1.5"/><path d="M7 7h.01"/>\
                <path d="M7 17h.01"/></svg>
                """
            }
        }
    }

    /// Whether calling it twice has the same effect as calling it once.
    ///
    /// Meaningful only where the tool is not read-only. `dispatch_cancel` and
    /// `dispatch_finish` name a state to reach, and a second call reaches the
    /// same one. `dispatch_start`, `dispatch_resume` and `dispatch_reply` each
    /// mint something new every time, and `backend_prove` runs a fresh worker.
    public var isIdempotent: Bool {
        switch self {
        case .cancel, .finish: true
        default: false
        }
    }
}

/// A tool's picture, as the protocol carries one: a URI and a MIME type, never
/// a character.
///
/// **INLINE, and that is the whole reason this ships at all.** `Icon.src` takes
/// a URI, and the obvious reading of that is a URL — an image cowork does not
/// have, served from a host cowork does not control, fetched by a client that
/// may have no network. A `data:` URI carries the drawing itself, so the icon is
/// SVG written in this repository's own source: text a person can read in a
/// diff, no binary asset in the tree, and nothing to fetch.
///
/// Base64 rather than a percent-encoded body, because an SVG is dense in the
/// characters a URI reserves and a hand-escaped one is a URI somebody eventually
/// gets wrong. The DRAWING stays readable in the source; the encoding happens
/// here, once.
///
/// One grey rather than a light icon and a dark one. The protocol allows a theme
/// per icon and cowork does not know which theme a client renders in — a stroke
/// that reads on both is honest about that, where guessing would be a picture
/// that disappears half the time.
public struct ToolIcon: Equatable, Sendable {
    /// The SVG itself, exactly as this file wrote it.
    public let drawing: String

    public init(drawing: String) {
        self.drawing = drawing
    }

    /// What the protocol carries: `data:image/svg+xml;base64,…`.
    public var source: String {
        "data:\(mimeType);base64,\(Data(drawing.utf8).base64EncodedString())"
    }

    /// Stated rather than left to be sniffed. A `data:` URI carries no file
    /// extension, so a client with no MIME type has only the bytes to go on —
    /// which is the case the field exists for.
    public var mimeType: String { "image/svg+xml" }

    /// An SVG is every size. Saying so is what stops a client picking one of a
    /// set of raster sizes that does not exist.
    public var sizes: [String] { ["any"] }
}

public extension CoworkTool {
    /// WHAT THIS TOOL'S STRUCTURED ANSWER LOOKS LIKE.
    ///
    /// Here for the reason the names and the titles are here: both layers read
    /// it, and a schema declared in the transport would be a second spelling of
    /// every key. Each arm points at the schema its own renderer declares beside
    /// the code that renders it, so there is one list per surface and nowhere to
    /// put a second.
    ///
    /// The four tools that share `DispatchStatus`'s renderer share its schema,
    /// which is not a shortcut: a separate list for each would be three more
    /// places to forget a field the renderer had grown.
    var outputSchema: AnswerSchema {
        // THE NUDGE, ON EVERY TOOL'S SCHEMA, IN ONE PLACE. The transport
        // prepends it to every reply, and every schema in this module is closed
        // — so a schema that did not admit it would make cowork's own answer
        // fail validation at the client. Applied here rather than beside each
        // renderer for the same reason it is prepended once rather than in
        // thirteen handlers: a surface that forgot it is a surface through which
        // a blocked worker goes unheard.
        declared.alsoCarryingTheNudge
    }

    private var declared: AnswerSchema {
        switch self {
        case .start, .resume: Self.mintSchema
        case .status, .wait, .cancel, .finish: DispatchStatus.schema
        case .reply: Self.replySchema
        case .output: OutputPages.schema
        case .list: Listing.pageSchema
        case .tags: Listing.tagsPageSchema
        case .backends: Capabilities.schema
        case .models: Catalogue.schema
        case .prove: Hands.schema
        }
    }

    /// The lines every reply that can return while its dispatch is STILL LIVE
    /// puts first: the call that advances it, the command that watches it, and
    /// the dispatch both are about.
    ///
    /// Optional but for the last, because cowork states a directive only where
    /// it established one — a dispatch nothing advances is told nothing, and an
    /// endpoint dispatch has no mirror to watch.
    static var directiveProperties: [AnswerSchema.Property] {
        [.init("next", .string),
         .init("monitor", .string),
         .init("monitor-bound", .string),
         .init("monitor-session", .string),
         .init("next-for", .string, required: true)]
    }

    /// What `dispatch_start` and `dispatch_resume` answer with: the directive,
    /// and the identifier every later call names.
    static var mintSchema: AnswerSchema {
        AnswerSchema(directiveProperties + [.init("id", .string, required: true)])
    }

    /// What `dispatch_reply` answers with. It is an ADMISSION and not a
    /// delivery, and the schema says so by carrying no word about the worker:
    /// the turn was committed durably and its transfer is still pending.
    static var replySchema: AnswerSchema {
        AnswerSchema(directiveProperties + [
            .init("reply-admission", .string, required: true),
            .init("in-response-to-turn", .number, required: true),
            .init("turn-id", .number, required: true),
            .init("input-transfer", .string, required: true),
        ])
    }

    /// What a ROLE tool answers with: everything `dispatch_start` says, plus
    /// which template composed this and the exact task it produced.
    ///
    /// `standing` only where the role carries its own — the prose the worker
    /// will have in front of it on every turn, put in front of the caller before
    /// the work runs.
    static var roleSchema: AnswerSchema {
        AnswerSchema(WorkerNudge.schemaProperties + directiveProperties + [
            .init("id", .string, required: true),
            .init("role", .string, required: true),
            .init("role-origin", .string, required: true),
            .init("role-digest", .string, required: true),
            .init("standing", .string),
            .init("task", .string, required: true),
        ])
    }

    /// Every name this build serves.
    static var served: Set<String> { Set(allCases.map(\.rawValue)) }

    /// The pre-2026-09-03 spelling of each tool, and what replaced it.
    ///
    /// **REFUSED, not aliased**, and that is ADR 031 clause 4 applied to twelve
    /// more names: a surface answering both spellings teaches callers that
    /// either is correct and doubles every future contract question. What the
    /// old names buy is one sentence — a caller who types `dispatch` is told
    /// `dispatch_start` by name, once, and never has to guess which of thirteen
    /// new words replaced the one it knew.
    ///
    /// `follow_up` and `send` are here too. They were removed by ADR 031 clause
    /// 4 with no forwarding at all, and a caller that typed one got
    /// `no such tool` — true, and no help. They resolve now for the same reason
    /// the twelve do.
    static let renamed: [String: CoworkTool] = [
        "dispatch": .start,
        "resume": .resume,
        "follow_up": .resume,
        "reply": .reply,
        "send": .reply,
        "finish": .finish,
        "cancel": .cancel,
        "status": .status,
        "wait": .wait,
        "output": .output,
        "list": .list,
        "tags": .tags,
        "capabilities": .backends,
        "catalogue": .models,
        "hands": .prove,
    ]

    /// What a caller who typed a retired spelling is told, or `nil` for a name
    /// that never named a tool here.
    ///
    /// It names the replacement EXACTLY, because the caller is a language model
    /// reading one line and a near-miss is another round trip. It also says the
    /// old name is gone rather than deprecated: a message that reads like a
    /// warning is one a caller retries.
    static func renaming(_ name: String) -> String? {
        guard let now = renamed[name] else { return nil }
        return "`\(name)` is not a tool cowork serves. It was renamed to "
            + "`\(now.rawValue)`: every tool is now `dispatch_*` for one piece of "
            + "work or `backend_*` for what can do the work. Call "
            + "`\(now.rawValue)` with the same arguments — the old spelling is "
            + "removed rather than aliased, so it will not start working again."
    }
}
