/// ONE TOOL ANSWER, HELD ONCE AND SHOWN TWICE.
///
/// Every tool cowork serves answers in the same `key: value` grammar, and every
/// renderer in this module used to build that answer the same way: a local
/// `var lines: [String]`, fifty conditional `append`s, and a `joined`. That is a
/// perfectly good way to write text and a terrible place to hang a second view
/// off, because the second view would have to be a SECOND WALK over the same
/// conditions — and two walks over fifty conditions drift. Silently, and in the
/// half nobody is reading at the time.
///
/// So the accumulator is this type instead. A renderer states its answer once,
/// as ORDERED ENTRIES; `text` folds them into the bytes that shipped yesterday
/// and `structured` walks them into the object an agent reads. Neither is
/// authored: both are derived, from one value, in one file. A field added to a
/// renderer appears in both views or in neither, and there is nowhere to put a
/// change that reaches only one.
///
/// ```
///                   ┌──────────► text        the wire a person reads
///   Answer ─────────┤                        (byte-identical to the
///                   └──────────► structured   grammar that shipped)
///                                             the object an agent reads
/// ```
///
/// ## The four things an answer is made of
///
/// ```
///   field       one `key: value` line          → one member
///   repeated    the same key on several lines  → one member holding an array
///   marker      a bare token, no value at all  → one member holding `true`
///   fenced      `--- banner ---` then verbatim → one member holding the text
///   nested      sub-answers, inline or apart   → an array, or one object
/// ```
///
/// ## Spacing is part of the value, not of the fold
///
/// Cowork's surfaces mix two separators. `status` puts every fact on its own
/// line; `backend_list`, `backend_models`, `dispatch_list` and `dispatch_tags`
/// put a BLANK line between blocks and single lines inside them. So an entry
/// carries the separator that precedes it, the fold drops the separator of
/// whatever comes first, and an answer with nothing in it renders empty rather
/// than as a stray newline — which is what `[].joined(separator:)` already did
/// and what several tools rely on.
///
/// ## Escaping is a decision the ENTRY makes, not the fold
///
/// The two views deliberately disagree about hostile text, and that is the whole
/// point of serving data beside a rendering:
///
/// ```
///   .exact     cowork's own word or a value it minted. Same in both.
///   .escaped   somebody else's text under a key that promises the EXACT value.
///              Text renders it through `HostileScalars`; the structure carries
///              the raw bytes, because an agent asked for data and an escaped
///              identifier names nothing.
///   .display   a `RenderedField`'s bounded, framed wire text. The SAME in both,
///              on purpose: `dispatch_list` says the exact task lives behind
///              `dispatch_status`, and a structured view that shipped the raw
///              text would quietly repeal that.
/// ```
public struct Answer: Equatable, Sendable {
    public var entries: [Entry]

    public init(_ entries: [Entry]) { self.entries = entries }

    /// What separates one piece of an answer from the piece before it.
    public enum Spacing: String, Equatable, Sendable {
        /// The next fact, on the next line. Every `key: value` grammar.
        case line = "\n"
        /// A new block: the separator `list`, `backend_list`, `backend_models`
        /// and `dispatch_tags` put between rows.
        case block = "\n\n"
    }

    /// One value, and the rule for showing it.
    public enum Scalar: Equatable, Sendable {
        /// Cowork's own vocabulary, or a value cowork minted. Identical in both
        /// views because there is nothing to render: a state word, an
        /// identifier, a path, a snapshot revision.
        case exact(String)
        /// Somebody else's text on a line that promises the exact value.
        ///
        /// The text goes through `HostileScalars.escaping`, exactly as it did
        /// before this type existed, so a name carrying a newline cannot open a
        /// line of cowork's. The structure carries the RAW bytes, which is the
        /// point: an agent reading `effort` wants the effort it can hand back to
        /// `dispatch_start`, and `\u{1B}` is not one.
        case escaped(String)
        /// A `RenderedField`'s wire text — already bounded, already escaped,
        /// already inside cowork's own bidi frame. The same in both views, and
        /// that is a ruling rather than an economy: these keys exist on surfaces
        /// that deliberately do NOT serve the exact value, and a structured view
        /// carrying the raw text would disclose what the text surface withholds.
        case display(String)
        /// Somebody else's SENTENCE, kept on one line.
        ///
        /// A narrower rule than `.escaped` and a deliberately different one: it
        /// is the newline that turns a value into a field, so only the newline
        /// and the backslash that keeps the grammar injective are folded, and
        /// ordinary prose comes back byte-identical. The structure carries the
        /// sentence whole — a structured member cannot become a field, so there
        /// is nothing there to defend against.
        case folded(String)
        case count(Int)
        case flag(Bool)

        /// The value as the wire spells it.
        public var line: String {
            switch self {
            case let .exact(text): text
            case let .escaped(text): HostileScalars.escaping(text)
            case let .display(wire): wire
            case let .folded(text): Self.folding(text)
            case let .count(number): "\(number)"
            case let .flag(state): "\(state)"
            }
        }

        /// The value as data.
        public var value: AnswerValue {
            switch self {
            case let .exact(text): .string(text)
            case let .escaped(text): .string(text)
            case let .display(wire): .string(wire)
            case let .folded(text): .string(text)
            case let .count(number): .number(number)
            case let .flag(state): .boolean(state)
            }
        }

        /// The fold, in the one place it is spelled.
        ///
        /// The grammar is injective — the backslash is escaped first — so
        /// exactly one source text decodes from every folded value, and a worker
        /// that writes the two characters `\n` itself gets `\\n` back rather
        /// than a line break somebody else's reader would honour.
        public static func folding(_ text: String) -> String {
            var folded = ""
            for scalar in text.unicodeScalars {
                switch scalar {
                case "\\": folded += #"\\"#
                case "\n": folded += #"\n"#
                case "\r": folded += #"\r"#
                case let other: folded.unicodeScalars.append(other)
                }
            }
            return folded
        }
    }

    /// Whether nested answers are a LIST of things or the one thing there is.
    ///
    /// `.one` is not `.many` with a bound: an empty `.one` renders no text and
    /// states no member at all, which is how "there is none" is said without
    /// inventing an empty object to stand for it.
    public enum Shape: Equatable, Sendable {
        case one
        case many
    }

    public struct Entry: Equatable, Sendable {
        public let content: Content
        public let spacing: Spacing

        init(_ content: Content, spacing: Spacing = .line) {
            self.content = content
            self.spacing = spacing
        }
    }

    public indirect enum Content: Equatable, Sendable {
        /// `key<joiner>value`. The joiner is `": "` for every ordinary field and
        /// `"="` for the `standing.*` facts, which have always spelled it that
        /// way and whose bytes are pinned by journeys.
        ///
        /// `recurring` marks a key that may be STATED MORE THAN ONCE at
        /// positions the text keeps apart — `teardown-hook` says `signalled`
        /// where its fault was one and `deadline-expired` two lines further
        /// down, with the hook's exit status between them. A JSON object cannot
        /// hold a key twice, so those collect into one array at the first
        /// occurrence's place; they are an array even when only one was stated,
        /// because a member whose type changed with how many facts happened to
        /// be true is a member no schema can describe.
        case field(key: String, value: Scalar, joiner: String, recurring: Bool)
        /// The same key on several lines — `diagnostic:`, `tag-display:`,
        /// `model-effort:`. An ARRAY in the structure, because a JSON object
        /// cannot hold one key twice and a caller reading the third diagnostic
        /// must not have to count lines for it.
        case repeated(key: String, values: [Scalar])
        /// A bare token with no value at all: `endpoint.standing-in-request`.
        /// Its presence is the whole fact, so the structure states it as `true`
        /// rather than as an empty string, which would read as a value nobody
        /// supplied.
        case marker(String)
        /// `--- banner ---` and then somebody else's bytes, verbatim and
        /// multi-line: a transcript, standing prose, an exact task.
        case fenced(banner: String, key: String, text: String)
        /// Sub-answers. Their lines are folded in here under this entry's
        /// spacing; their members become an array (or, for `.one`, an object).
        ///
        /// A `banner` opens the region in the text — which is what
        /// `--- liveness ---` is — and changes nothing about the structure,
        /// because a key is already a region.
        case nested(key: String, banner: String?, shape: Shape, answers: [Answer])
    }

    // MARK: The two views

    /// The bytes on the wire.
    public var text: String {
        var rendered = ""
        var first = true
        for (spacing, piece) in pieces {
            if !first { rendered += spacing.rawValue }
            rendered += piece
            first = false
        }
        return rendered
    }

    /// The same answer as data. Always an object at the top, because MCP's
    /// `structuredContent` is an object and a schema over anything else is not
    /// one a client will check.
    public var structured: AnswerValue { .object(members) }

    /// The members this answer contributes, in the order the text states them.
    ///
    /// ORDERED here, which a JSON object is not — so this is a property of the
    /// value rather than a promise about the wire: two reads of one answer
    /// build the same members in the same order, and what a serialiser does
    /// with them afterwards is its own business. The order is kept because the
    /// text's order is a decision the renderers made, and throwing it away at
    /// the seam would make the two views harder to compare than they need to
    /// be — which is what the agreement suite does for a living.
    public var members: [AnswerValue.Member] {
        var members: [AnswerValue.Member] = []
        /// Where a recurring key's array already sits, so a second statement of
        /// it joins that array rather than making a duplicate key.
        var collecting: [String: Int] = [:]
        for entry in entries {
            switch entry.content {
            case let .field(key, value, _, recurring):
                guard recurring else {
                    members.append(.init(key: key, value: value.value))
                    continue
                }
                if let placed = collecting[key],
                   case let .list(existing) = members[placed].value {
                    members[placed] = .init(key: key, value: .list(existing + [value.value]))
                } else {
                    collecting[key] = members.count
                    members.append(.init(key: key, value: .list([value.value])))
                }
            case let .repeated(key, values):
                // ABSENT, not empty, exactly as the text is. A dispatch with no
                // diagnostics renders no `diagnostic:` line, and an empty array
                // here would be the structure making a claim — "cowork looked
                // and there were none" — that the text does not make.
                guard !values.isEmpty else { continue }
                members.append(.init(key: key, value: .list(values.map(\.value))))
            case let .marker(token):
                members.append(.init(key: token, value: .boolean(true)))
            case let .fenced(_, key, text):
                members.append(.init(key: key, value: .string(text)))
            case let .nested(key, _, shape, answers):
                switch shape {
                case .many:
                    members.append(.init(key: key,
                                         value: .list(answers.map(\.structured))))
                case .one:
                    // ABSENT, not empty. A liveness region nobody could read and
                    // a probe that answered nothing are facts about absence, and
                    // an empty object standing in for either would be cowork
                    // reporting a look it never made.
                    if let only = answers.first {
                        members.append(.init(key: key, value: only.structured))
                    }
                }
            }
        }
        return members
    }

    /// Every piece of text this answer contributes, each with the separator that
    /// precedes it. The fold above drops the first separator; nothing else in
    /// the type has an opinion about where a block begins.
    private var pieces: [(Spacing, String)] {
        var pieces: [(Spacing, String)] = []
        for entry in entries {
            switch entry.content {
            case let .field(key, value, joiner, _):
                pieces.append((entry.spacing, "\(key)\(joiner)\(value.line)"))
            case let .repeated(key, values):
                guard !values.isEmpty else { continue }
                pieces.append((entry.spacing,
                               values.map { "\(key): \($0.line)" }.joined(separator: "\n")))
            case let .marker(token):
                pieces.append((entry.spacing, token))
            case let .fenced(banner, _, text):
                pieces.append((entry.spacing, "--- \(banner) ---\n\(text)"))
            case let .nested(_, banner, _, answers):
                for answer in answers {
                    let opened = banner.map { "--- \($0) ---\n" } ?? ""
                    pieces.append((entry.spacing, opened + answer.text))
                }
            }
        }
        return pieces
    }
}

// MARK: Building one

public extension Answer.Entry {
    typealias Scalar = Answer.Scalar
    typealias Spacing = Answer.Spacing
    typealias Entry = Answer.Entry

    /// `key: value`.
    static func field(_ key: String, _ value: Scalar,
                      spacing: Spacing = .line) -> Entry {
        Entry(.field(key: key, value: value, joiner: ": ", recurring: false),
              spacing: spacing)
    }

    /// `key: value` for a key the text may state more than once, at places it
    /// keeps apart. An array in the structure, always — see `Content.field`.
    static func recurring(_ key: String, _ value: Scalar) -> Entry {
        Entry(.field(key: key, value: value, joiner: ": ", recurring: true))
    }

    /// `key=value` — the `standing.*` grammar, which has always spelled it this
    /// way and whose bytes journeys pin.
    static func pair(_ key: String, _ value: Scalar) -> Entry {
        Entry(.field(key: key, value: value, joiner: "=", recurring: false))
    }

    /// The same key on several lines.
    static func repeated(_ key: String, _ values: [Scalar]) -> Entry {
        Entry(.repeated(key: key, values: values))
    }

    /// A bare token whose presence is the fact.
    static func marker(_ token: String) -> Entry {
        Entry(.marker(token))
    }

    /// `--- banner ---` and somebody else's verbatim bytes. The structured key
    /// defaults to the banner, because they name the same thing.
    static func fenced(_ banner: String, key: String? = nil, _ text: String) -> Entry {
        Entry(.fenced(banner: banner, key: key ?? banner, text: text))
    }

    /// A list of sub-answers: rows of a page, models under a backend.
    static func list(_ key: String, _ answers: [Answer],
                     spacing: Spacing = .block) -> Entry {
        Entry(.nested(key: key, banner: nil, shape: .many, answers: answers),
              spacing: spacing)
    }

    /// At most one sub-answer, behind a banner of cowork's own. Absent when
    /// there is none, in both views.
    static func region(_ key: String, banner: String? = nil, _ answer: Answer?,
                       spacing: Spacing = .line) -> Entry {
        Entry(.nested(key: key, banner: banner, shape: .one,
                      answers: answer.map { [$0] } ?? []),
              spacing: spacing)
    }
}

/// An answer as data: the small JSON shape cowork's structured content is.
///
/// Its own type rather than the SDK's, because `CoworkKit` cannot import MCP —
/// what the tools MEAN lives here and the transport lives one target up. The
/// conversion in `Sources/Cowork` is total and mechanical, so there is nothing
/// in it to disagree with.
public enum AnswerValue: Equatable, Sendable {
    case string(String)
    case number(Int)
    case boolean(Bool)
    case list([AnswerValue])
    case object([Member])

    /// One key and its value. A struct rather than a dictionary entry because
    /// ORDER is kept: a structured answer serialises the same way twice.
    public struct Member: Equatable, Sendable {
        public let key: String
        public let value: AnswerValue

        public init(key: String, value: AnswerValue) {
            self.key = key
            self.value = value
        }
    }
}
