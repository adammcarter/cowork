import Foundation

/// One caller-supplied value, rendered EXACTLY ONCE into the visible escape
/// grammar and wrapped in the renderer's own bidi frame (the 2026-08-05
/// list-escaping design, v5).
///
/// This type is the whole of the double-escaping defence, and it is
/// structural rather than remembered: raw record text goes in through the one
/// initialiser, the framed wire text comes out through `wire` — readable only
/// inside this file, by `DispatchRow.rendered` — and no function over
/// arbitrary strings is exposed in between. A value that CANNOT reach the
/// renderer twice never renders twice, and a raw field cannot reach a row
/// without becoming one of these first.
///
/// What the rendering does, in order, because the order is a rule:
///
/// 1. **Escape, per Unicode scalar.** The profile is a PROPERTY SET, not a
///    list — `Cc`, `Cf`, `Zl`, `Zp`, `Default_Ignorable_Code_Point`,
///    noncharacters, and the literal backslash — so U+2028, the Hangul
///    fillers and the tag characters are caught by classification rather
///    than by somebody having thought of them. A safe scalar passes through
///    byte-identical; an unsafe one renders as `\u{HEX}` (uppercase, no
///    leading zeroes) and a backslash as `\\`, which keeps the grammar
///    injective: every rendered field decodes to exactly one source text.
/// 2. **Bound the ESCAPED text, in whole tokens.** Escaping inflates — 2048
///    ESC characters render as 12,288 bytes — so bounding the raw text first
///    would reopen the oversized-row dead end through the escape path. The
///    walker emits one indivisible token per raw scalar (the scalar's whole
///    UTF-8 bytes, or one whole escape) and appends it only when ALL of it
///    fits. No post-render cut exists anywhere, which is what makes a partial
///    `\u{1` impossible rather than merely unlikely.
/// 3. **Frame, after escaping.** Ordinary Hebrew or Arabic reorders
///    neighbouring ASCII through the bidi algorithm itself, no control
///    character required, so escaping controls was never enough. The rendered
///    content is wrapped in FSI…PDI owned by cowork — a caller-supplied
///    isolate was already escaped in step 1, so the only active isolates on
///    the wire are the renderer's own. The frame lives OUTSIDE the content
///    budget and inside final-row accounting.
public struct RenderedField: Equatable, Sendable {
    /// The wire text: the renderer's FSI, the escaped bounded content, the
    /// matching PDI. `fileprivate` on purpose — the only reader is
    /// `DispatchRow.rendered`, so nothing can extract the text and feed it
    /// back through a renderer, and no adapter can bypass the row type.
    fileprivate let wire: String
    /// Whether any RAW scalar went unrepresented — the one meaning truncation
    /// has. A value that fits raw but overflows escaped is truncated, because
    /// that is the truth; a value transformed but complete is not.
    public let truncated: Bool

    /// The one way in. `budget` bounds the escaped content in bytes.
    init(_ raw: String, within budget: Int) {
        // The checked floor: the largest token is the ten-byte `\u{10FFFF}`,
        // and a budget under one whole token would truthfully emit an empty
        // field — a bound honoured and a purpose defeated. Every field budget
        // is a compile-time constant, so a violation here is a programmer
        // error and never a runtime path.
        precondition(budget >= Self.largestTokenBytes,
                     "a field budget below one whole token cannot promise progress")
        var content = String.UnicodeScalarView()
        var spent = 0
        var wholeTextRepresented = true
        for scalar in raw.unicodeScalars {
            if Self.requiresEscape(scalar) {
                let token = Self.escapeToken(scalar)
                let width = token.utf8.count
                guard spent + width <= budget else { wholeTextRepresented = false; break }
                content.append(contentsOf: token.unicodeScalars)
                spent += width
            } else {
                let width = Self.utf8Width(scalar)
                guard spent + width <= budget else { wholeTextRepresented = false; break }
                content.append(scalar)
                spent += width
            }
        }
        wire = "\u{2068}" + String(content) + "\u{2069}"
        truncated = !wholeTextRepresented
    }

    /// The most bytes one token can be: `\u{10FFFF}`, ten of them.
    fileprivate static let largestTokenBytes = 10

    private static func requiresEscape(_ scalar: Unicode.Scalar) -> Bool {
        HostileScalars.requiresEscape(scalar)
    }

    private static func escapeToken(_ scalar: Unicode.Scalar) -> String {
        HostileScalars.token(scalar)
    }

    /// How many UTF-8 bytes a scalar occupies, without rendering it first.
    private static func utf8Width(_ scalar: Unicode.Scalar) -> Int {
        switch scalar.value {
        case ..<0x80: 1
        case ..<0x800: 2
        case ..<0x1_0000: 3
        default: 4
        }
    }

    /// What ONE scalar costs on the wire once rendered: a whole escape token,
    /// or its own UTF-8 bytes. The unit the byte budget is spent in, measured
    /// rather than rendered, so nothing here builds a string it will throw away.
    fileprivate static func escapedWidth(of scalar: Unicode.Scalar) -> Int {
        requiresEscape(scalar) ? escapeToken(scalar).utf8.count : utf8Width(scalar)
    }

    /// What one whole `Character` costs, which is the sum of its scalars' —
    /// and the number a grapheme-boundary walk has to look at BEFORE it appends
    /// anything, because a grapheme is not a bounded unit.
    fileprivate static func escapedWidth(of character: Character) -> Int {
        character.unicodeScalars.reduce(0) { $0 + escapedWidth(of: $1) }
    }
}

public extension RenderedField {
    /// Which of the two bounds stopped a head — said out loud, because a caller
    /// handed 280 whole characters and one that ran out of bytes inside a single
    /// grapheme are in different situations and only one of them can ask for
    /// more of the same kind.
    enum Bound: String, Equatable, Sendable {
        /// Nothing was left out: the whole text is represented.
        case none
        /// The character count stopped it — the ordinary case for ordinary text.
        case characters
        /// The byte budget stopped it, which on this walk can only happen inside
        /// one pathological `Character`.
        case bytes
    }

    /// The OPENING of a caller's text, bounded twice and rendered through the
    /// one renderer — plus the two facts about the cut that a reader cannot
    /// derive from the rendering itself.
    ///
    /// A second walk rather than a second escape grammar, and deliberately not a
    /// change to `RenderedField`'s own initialiser: `list`'s cutting behaviour is
    /// pinned by the scar at `EscapedListRenderingTests.swift:439` and must not
    /// move. The two walks answer different questions. `list` bounds a preview in
    /// BYTES and cuts between scalars, because a row's budget is a byte budget
    /// and nothing else. `status` bounds a head in CHARACTERS, because
    /// recognition is what a head is for and 280 characters is what a person was
    /// promised — and then in bytes as well, because 280 characters is not a
    /// bound at all: one grapheme can carry ten thousand combining marks
    /// (`use-cases/dispatch-enumeration.yml:1067`), so a pure character walk is
    /// unbounded in exactly the case that matters.
    ///
    /// The order is the rule. A whole `Character` is appended only while BOTH
    /// bounds still allow it, so no grapheme is ever cut in half — there is no
    /// spelling of half a family emoji that is honest. The one exception is the
    /// pathological one: if the FIRST `Character` alone will not fit the byte
    /// budget, the walk falls back to `list`'s scalar-token walk INSIDE that one
    /// character, which is what guarantees progress and terminates a combining
    /// flood. Nothing whole was represented there, so `charactersRepresented` is
    /// zero and the caller is told that the one character it has is partial.
    ///
    /// It holds a `RenderedField` and renders through it rather than beside it.
    /// The raw prefix goes in through the ONE way in, under a budget it provably
    /// fits, so the escaped bytes are the shipped renderer's and this type adds
    /// no second grammar that could drift from it. `RenderedField.truncated` is
    /// deliberately not forwarded: it would say `false` about a head that was
    /// cut, because the cut happened before the text reached it.
    struct BoundedHead: Equatable, Sendable {
        private let field: RenderedField
        /// How many WHOLE `Character`s of the raw text the head represents.
        /// Whole, because a partial grapheme is not a represented one — reporting
        /// a partial as represented would tell a caller it is holding a character
        /// it is not.
        public let charactersRepresented: Int
        /// Which bound stopped it, or `none` when nothing did.
        public let boundBy: Bound

        init(_ raw: String, characters: Int, within budget: Int) {
            var prefix = String.UnicodeScalarView()
            var spent = 0
            var taken = 0
            var bound = Bound.none

            for character in raw {
                // The CHARACTER bound first, checked before the next character
                // is measured: a head that has taken everything it was asked for
                // is finished whatever the next character costs.
                if taken == characters { bound = .characters; break }
                let width = RenderedField.escapedWidth(of: character)
                // BEFORE appending, never after. A budget checked after the fact
                // is a budget already overspent, and the whole point of the byte
                // cap is that a single grapheme can overspend it by twenty
                // thousand bytes.
                if spent + width > budget {
                    bound = .bytes
                    // Only when nothing whole has been taken. Otherwise the head
                    // simply ends at the last character that fit, which is the
                    // honest cut; falling back here would split a grapheme that
                    // had a whole-character boundary available right behind it.
                    if taken == 0 {
                        for scalar in character.unicodeScalars {
                            let scalarWidth = RenderedField.escapedWidth(of: scalar)
                            guard spent + scalarWidth <= budget else { break }
                            prefix.append(scalar)
                            spent += scalarWidth
                        }
                    }
                    break
                }
                prefix.append(contentsOf: character.unicodeScalars)
                spent += width
                taken += 1
            }

            // Through the one way in, under a budget the prefix provably fits —
            // `spent` is what it costs, measured by the same arithmetic the
            // renderer spends in — so the renderer cuts nothing and the bytes on
            // the wire are its own. The floor is its precondition: a budget below
            // one whole token is refused, and a head this short has nothing left
            // to cut anyway.
            field = RenderedField(String(prefix),
                                  within: max(spent, RenderedField.largestTokenBytes))
            charactersRepresented = taken
            boundBy = bound
        }

        /// The head's one wire line: `<name>-display: ⟨FSI⟩…⟨PDI⟩`.
        ///
        /// Forwarded rather than exposing the field, for the reason `wire` is
        /// `fileprivate`: a reader that could take the text back out could feed
        /// it through a renderer a second time.
        func displayLine(_ name: String) -> String { field.displayLine(name) }

        /// The head as one answer entry. Forwarded for the same reason
        /// `displayLine` is: the wire text never leaves the type as text.
        func displayEntry(_ name: String) -> Answer.Entry { field.displayEntry(name) }
    }
}

/// The escape PROFILE, in one place, because two of them is how a character
/// slips between them.
///
/// `RenderedField` is the whole double-escaping defence for `list` and
/// `capabilities` — one way in, one framed way out, and no function over
/// arbitrary strings exposed in between.
///
/// **`status` uses it for the task head and for nothing else, and the split is
/// the point.** `backend:`, `workspace:` and the identifiers still cannot go
/// through it: that grammar promises `backend: <the exact name>`, a caller reads
/// those values back and hands them to `dispatch`, and a bidi frame or a
/// `-display` key would change what those lines MEAN. They take
/// `escaping(_:)` below — the same classification, no bound and no frame.
///
/// The task is the one field on that surface where none of that holds. It is
/// already `task-display:` under a `-display` key, it is bounded, and the exact
/// text is asked for by name rather than copied off a line — so it is a
/// rendering that announces itself as one, and the frame is exactly what it
/// needs. What every field here shares either way is the classification, so a
/// scalar that is hostile in a list row is hostile in a status too.
///
/// **PUBLIC**, and only because the two views have to be checkable against each
/// other from outside this module. The structured view of an escaped field
/// carries the RAW bytes and the text view carries this rendering of them, so
/// the journey that proves the two agree has to be able to spell the mapping —
/// and a second copy of the profile in a test would be a test able to pass
/// against a grammar cowork does not use.
public enum HostileScalars {
    /// The v5 escape profile, as a PROPERTY SET rather than a list — `Cc`,
    /// `Cf`, `Zl`, `Zp`, `Default_Ignorable_Code_Point`, noncharacters, and the
    /// literal backslash — so U+2028, the Hangul fillers and the tag characters
    /// are caught by classification rather than by somebody having thought of
    /// them. Everything else passes through untouched: escaping ordinary text
    /// would make every non-ASCII task unreadable and the tool worse than the
    /// attack. The classification is the toolchain's; the test suite computes it
    /// independently and pins the grammar, so a Unicode-table upgrade that moves
    /// a scalar between classes fails a named fixture rather than drifting.
    static func requiresEscape(_ scalar: Unicode.Scalar) -> Bool {
        if scalar == "\\" { return true }
        let properties = scalar.properties
        if properties.isDefaultIgnorableCodePoint || properties.isNoncharacterCodePoint {
            return true
        }
        switch properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator: return true
        default: return false
        }
    }

    /// The canonical token: `\\` for a backslash — which is what keeps the
    /// grammar injective, or a caller could WRITE what looks like an escape —
    /// otherwise `\u{HEX}`, uppercase, no leading zeroes, no other spelling.
    static func token(_ scalar: Unicode.Scalar) -> String {
        scalar == "\\" ? #"\\"#
            : #"\u{"# + String(scalar.value, radix: 16, uppercase: true) + "}"
    }

    /// One caller-supplied value as a `key: value` line's value — the same
    /// grammar, with no bound and no bidi frame.
    ///
    /// Unbounded because `status` reads ONE record on purpose and is the
    /// surface a bounded list row sends a caller to for exact text; unframed
    /// because the frame would land inside a value callers copy back. A safe
    /// string passes through byte-identical, so an ordinary backend name
    /// renders exactly as it always did.
    public static func escaping(_ text: String) -> String {
        var rendered = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if requiresEscape(scalar) {
                rendered.append(contentsOf: token(scalar).unicodeScalars)
            } else {
                rendered.append(scalar)
            }
        }
        return String(rendered)
    }
}

extension RenderedField {
    /// One whole wire line for this field: `<name>-display: ⟨FSI⟩…⟨PDI⟩`.
    ///
    /// Here, in `RenderedField`'s own file, because `wire` is `fileprivate` and
    /// must stay that way — a reader that could take the text back out could
    /// feed it through a renderer a second time, which is the one thing this
    /// type exists to make impossible. A whole formatted line escapes instead of
    /// a value, so `Capabilities` renders its rows through the shipped renderer
    /// rather than growing a second escape grammar. Two of those is how a
    /// character slips between them.
    func displayLine(_ name: String) -> String { "\(name)-display: \(wire)" }

    /// The same field as one answer ENTRY, so a renderer can state it once and
    /// have both views of it.
    ///
    /// The wire text is what travels in BOTH views, and that is a ruling. These
    /// keys exist on surfaces that deliberately do not serve the exact value —
    /// `list` sends a caller to `dispatch_status` for the real task — so a
    /// structured view carrying the raw bytes would repeal in data what the text
    /// still withholds.
    func displayEntry(_ name: String) -> Answer.Entry {
        .field("\(name)-display", displayScalar)
    }

    /// The wire text as a scalar, for the keys a renderer names itself.
    var displayScalar: Answer.Scalar { .display(wire) }
}

/// One row of a `list` page: what a caller holding no identifier is shown
/// about one dispatch, with every field bounded and no exceptions
/// (the 2026-08-04 `list` design, v6, rendered through the 2026-08-05
/// list-escaping design, v5).
///
/// The bound is the decision four design versions died on. A page budget in
/// front of an unbounded row is not a budget: put a task larger than a whole
/// page before that page and every available move breaks a promise — return
/// it and the budget is a lie, skip it and advance and a dispatch is hidden,
/// skip it without advancing and the cursor stalls, fault the page and
/// everything after it is unreachable. There is no fifth move, so the ROW is
/// frozen with a maximum instead, and the page byte budget is required to be
/// at least one maximum row. That is what makes paging total.
///
/// A row is metadata and never a transcript. What a worker said is read with
/// `status` and `output`, on purpose: a listing that carried every worker's
/// words would be an unbounded page and a bulk disclosure at once. The
/// verdict's diagnostics stay out for the same reason — an unbounded array of
/// unbounded strings belongs to `status`, where one record is being read on
/// purpose.
public struct DispatchRow: Equatable, Sendable {
    /// `d_` plus a UUID — validated before it became a row, so it is the 38
    /// bytes the design's row table declares, never whatever a directory in
    /// the root happens to be called.
    public let id: String
    public let kind: Kind

    public enum Kind: Equatable, Sendable {
        /// A record cowork read whole and projected into bounded facts.
        case dispatch(Facts)
        /// A candidate cowork could not read — tagged, never skipped and never
        /// fatal. `Ownership.sweep` already steps over one bad record rather
        /// than abandoning every other owner's work, and `list` must not be
        /// less robust than the sweep it shares a store with. Skipping instead
        /// would let a dispatch vanish behind the cursor entirely, which is
        /// worse than any honest tag.
        case damaged(Damage, DamageDetail)
    }

    /// A fixed code a caller can branch on, never a sentence it has to read.
    public enum Damage: String, Equatable, Sendable {
        /// The record file could not be OPENED, or is too large to project.
        /// Distinct from `undecodable` because a person fixes this one with a
        /// permission — calling it damage would send them looking for
        /// corruption that is not there.
        case unreadable
        /// The bytes were read and do not rebuild into a dispatch record.
        case undecodable
        /// The directory is reserved and its record is not installed yet — the
        /// window ADR 021 clause 3 leaves between minting an identifier and
        /// installing its record. Returned rather than suppressed: suppressing
        /// it is how a dispatch vanishes behind the cursor entirely.
        case initialising
    }

    /// The detail beside a damage code, CLOSED at the type (round 5,
    /// obligations 24–26): every case renders a fixed printable-ASCII
    /// sentence, and the only variable parts are bounded integers rendered as
    /// canonical decimal. There is deliberately no case carrying a `String` —
    /// a future `localizedDescription`, coding path, filename or source
    /// fragment cannot enter this trusted path without adding a case here,
    /// and adding a case here is a decision a review sees. A string-bearing
    /// damage fact must travel as a `RenderedField` instead, escaped and
    /// framed like any other caller text.
    ///
    /// Text built only from these parts needs neither escaping nor a bidi
    /// frame, which is why a damage row is exempt from both — the exemption
    /// is bought by this closure, not assumed.
    public enum DamageDetail: Equatable, Sendable {
        /// ADR 021 clause 3's window: the directory is reserved and its
        /// record is not installed yet.
        case reservedNotInstalled
        /// Valid bytes, too many of them: over the pre-decode limit a
        /// projection will read at all.
        case overProjectionLimit(bytes: UInt64, limit: UInt64)
        /// The OPEN failed — usually a permission, and the sentence says so.
        case couldNotBeOpened
        /// The bytes were read and do not rebuild into a dispatch record.
        case doesNotRebuild

        /// The sentence a caller reads. Bounded by construction — the longest
        /// variant is fixed words plus two twenty-digit integers, far under
        /// `Listing.Bound.detailBytes` — rather than measured and cut at run
        /// time, so there is no truncation path here to get wrong.
        var text: String {
            switch self {
            case .reservedNotInstalled:
                "reserved, and its record is not installed yet; a fresh "
                    + "traversal or `dispatch_status` reads whatever comes of it"
            case let .overProjectionLimit(bytes, limit):
                "the record is \(bytes) bytes, over the \(limit)-byte "
                    + "limit a projection will read; nothing cowork writes is that large"
            case .couldNotBeOpened:
                "the record file exists and could not be opened; a permission "
                    + "this account does not hold is the usual reason"
            case .doesNotRebuild:
                "the bytes on disk do not rebuild into a dispatch record "
                    + "this build can read"
            }
        }
    }

    /// The projection of one whole record. Separate facts stay separate:
    /// containment, settlement, persistence and the generation are four
    /// different questions, and collapsing any two would have a caller either
    /// waiting for evidence that has already arrived or trusting a check that
    /// never happened.
    ///
    /// Every field that carries another caller's words is a `RenderedField` —
    /// consumed from the raw record exactly once, at construction, and never
    /// again renderable. The remaining strings are fixed vocabularies the
    /// renderer owns (`state`, `containment`, `settlement`, `persistence`,
    /// the verdict's two enums), which is what entitles them to travel bare.
    public struct Facts: Equatable, Sendable {
        public let backend: RenderedField
        public let state: String
        public let generation: UInt64
        /// `value (strength)`, or `nil` while nothing has ended. The strength
        /// travels with the value because a caller is entitled to know a
        /// `succeeded` came from an exit status rather than from a worker
        /// declaring itself finished. No diagnostics — see the type comment.
        public let verdict: String?
        public let containment: String
        public let settlement: String
        /// What a marker can PROVE about the write: `committed` or
        /// `uncertain`. Read from outside the record, so absence of proof
        /// reads as uncertainty and never as commitment.
        public let persistence: String
        /// The opening of the task, escaped and bounded. Data and never an
        /// instruction — the whole hostile repertoire arrives as visible
        /// escapes, so another caller's words cannot forge a row, colour a
        /// terminal or reorder a line in output an orchestrating model reads.
        public let task: RenderedField
        /// WHAT THE DISPATCH IS FOR, in the words of whoever handed the work
        /// over — escaped and bounded exactly as the task is, and for the same
        /// reason: it is another caller's text and it reaches a panel, a
        /// terminal and an orchestrating model's context.
        ///
        /// `nil` for a record written before intents existed, rendered as
        /// `none supplied` in the renderer's own words. An absent LINE would
        /// read as a build that forgot to say, and the difference between "this
        /// dispatch was never labelled" and "this row does not report labels"
        /// is exactly what a reader is entitled to.
        public let intent: RenderedField?
        /// The accepting process's birth observation, preserved as a separate
        /// fact from this reader's process and rendered through the same
        /// escaping boundary as every external string.
        public let origin: DispatchOrigin?
        /// The worker the record holds, for the one fact a row states about
        /// it: when it began. Nil until something has been spawned.
        public let worker: RecordedWorker?
        /// Caller-chosen worker groups. Each is rendered independently so a
        /// separator can never become part of, or be forged by, a tag.
        public let tags: [RenderedField]
        /// The true length in bytes of the RAW task, said plainly beside the
        /// preview rather than implied by it — independent of rendered size.
        public let taskBytes: Int
        /// `nil` when cowork applied no directory-changing action — rendered
        /// as `none applied`, `Status.rendered`'s own words, because an absent
        /// line would read as a workspace nobody recorded and applying no
        /// directory action is a choice somebody made.
        public let workspace: RenderedField?
        /// One renderer-owned word about teardown, or `nil` for the
        /// undeclared record — whose row grammar is exactly the v5 grammar,
        /// byte for byte. `reclaimed` is a fact whose reclaim removed the
        /// directory or found it already gone; `held` is a declared, terminal
        /// record with no fact — kept on purpose, and the WHY belongs to
        /// `status`. Either word may carry the `verdict` field's kind of
        /// qualifier — `reclaimed (hook_fault)` — when the caller's own
        /// cleanup did not run: the directory's fate stays the headline, and
        /// an unqualified word beside a faulted hook stage would report a
        /// cleanup that never happened as one that did.
        public let teardown: String?
    }

    /// The lines a caller reads, in the grammar `status` already renders —
    /// `key: value`, one fact a line — so a caller reading one surface after
    /// the other does not have to learn two grammars.
    ///
    /// Spelled here rather than in the transport for the reason
    /// `DispatchStatus.rendered` gives: which facts appear, in what order, and
    /// how absence is spelt are decisions, and a decision made inside the MCP
    /// layer is one no test below the transport can reach. It is also what the
    /// page byte budget is measured against, and a budget measured against
    /// anything other than what is actually sent is not a budget.
    ///
    /// The row spells it `settlement:`, not `status`'s `output:` — a list row
    /// also carries `persistence`, and `output:` beside it would read as a
    /// transcript field rather than the settlement fact it is. Renaming the
    /// line in `status` is deliberately not this slice (design decision 4).
    ///
    /// On a text wire the key IS the structure, so every transformed caller
    /// value travels under a `-display` key — `task-display:`,
    /// `workspace-display:`, `backend-display:` — and the old `task:`,
    /// `workspace:` and `backend:` keys are REMOVED, never aliased: a real
    /// path with one backslash renders with two, and on macOS the rendering
    /// can name a DIFFERENT valid path, so an operational-looking key would
    /// be a working trap for any machine consumer that copied it back into
    /// `dispatch`. The exact task, path and backend stay behind `status`.
    /// `task-bytes`, `task-truncated` and `workspace-truncated` keep their
    /// names because they never lied: they state facts about the RAW values.
    public var rendered: String { answer.text }

    /// The same row as the ONE VALUE both views come off — the text the page
    /// budget is measured against, and the object a caller reads.
    public var answer: Answer {
        switch kind {
        case let .damaged(code, detail):
            // A fixed code PLUS a detail: the detail has to be there, or a
            // caller is told a record is unreadable and nothing about which
            // one or why. Trusted bare — no escaping, no frame — because
            // `DamageDetail` is closed to fixed ASCII and bounded integers;
            // an arbitrary string cannot get in to need either.
            return Answer([.field("id", .exact(id)),
                           .field("error", .exact(code.rawValue)),
                           .field("detail", .exact(detail.text))])
        case let .dispatch(facts):
            var lines: [Answer.Entry] = [
                .field("id", .exact(id)),
                .field("backend-display", facts.backend.displayScalar),
                .field("state", .exact(facts.state)),
                .field("generation", .exact("\(facts.generation)")),
            ]
            if let verdict = facts.verdict {
                lines.append(.field("verdict", .exact(verdict)))
            }
            // `none applied` travels bare, outside any frame: they are the
            // renderer's own words for a choice somebody made, not a rendering
            // of caller text — exempt for the same reason the damage detail
            // and the cursor are.
            lines += [
                .field("containment", .exact(facts.containment)),
                .field("settlement", .exact(facts.settlement)),
                .field("persistence", .exact(facts.persistence)),
                .field("intent-display",
                       facts.intent?.displayScalar ?? .exact("none supplied")),
                .field("task-display", facts.task.displayScalar),
                .field("task-bytes", .count(facts.taskBytes)),
                .field("task-truncated", .flag(facts.task.truncated)),
                .field("workspace-display",
                       facts.workspace?.displayScalar ?? .exact("none applied")),
                .field("workspace-truncated", .flag(facts.workspace?.truncated ?? false)),
            ]
            // An ARRAY in the structure, for the reason each label is rendered
            // independently on the wire: a separator can never become part of,
            // or be forged by, a tag — and a key stated twice is a key an
            // object cannot hold.
            lines.append(.repeated("tag-display", facts.tags.map(\.displayScalar)))
            // LAST, and only for a declared record: the exact-grammar pin on
            // the v5 row covers every undeclared record, and appending after
            // the pinned keys is what lets the word exist without moving it.
            if let teardown = facts.teardown {
                lines.append(.field("teardown", .exact(teardown)))
            }
            if let origin = facts.origin {
                // The SAME eleven lines `status` states, from one spelling.
                // They were two byte-identical copies with no reason to differ
                // and every freedom to.
                lines += DispatchOrigin.entries(of: origin)
            }
            lines += WorkerStart.entries(of: facts.worker)
            return Answer(lines)
        }
    }
}

public extension DispatchRow {
    /// One row as data — the union of a readable row and a damaged one.
    ///
    /// ONE schema and not two, because a page carries both kinds and a caller
    /// reads the array without choosing which it is about to meet. `id` is the
    /// only key both shapes always state; `error` and `detail` are how a damaged
    /// row says what it is, and their absence is how a readable one does.
    static var schema: AnswerSchema {
        AnswerSchema([
            .init("id", .string, required: true),
            .init("error", .string),
            .init("detail", .string),
            .init("backend-display", .string),
            .init("state", .string),
            .init("generation", .string),
            .init("verdict", .string),
            .init("containment", .string),
            .init("settlement", .string),
            .init("persistence", .string),
            .init("intent-display", .string),
            .init("task-display", .string),
            .init("task-bytes", .number),
            .init("task-truncated", .boolean),
            .init("workspace-display", .string),
            .init("workspace-truncated", .boolean),
            .init("tag-display", .strings),
            .init("teardown", .string),
            // Only a FILTERED page states these, and only about a candidate
            // whose membership cowork could not establish.
            .init("filter-membership", .string),
            .init("filter-unknown-fields", .string),
        ] + DispatchOrigin.schemaProperties + WorkerStart.schemaProperties)
    }
}

public extension Listing {
    /// A page of rows. The rows are an ARRAY under a key the wire spells with a
    /// blank line between blocks — the one thing the structure has to name that
    /// the text does not, and it names nothing new.
    static var pageSchema: AnswerSchema {
        AnswerSchema([
            .init("dispatches", .list(DispatchRow.schema), required: true),
            // Only a filtered page owes the caller its proof of progress, and
            // the three lines that say what its search actually did — so a
            // page of zero rows is never mistaken for an empty store.
            .init("advanced-this-page", .number),
            .init("matched", .number),
            .init("examined", .number),
            .init("more-remain", .boolean),
            // ABSENT is how a traversal ends, here exactly as on the wire.
            .init("cursor", .string),
        ])
    }

    static var tagsPageSchema: AnswerSchema {
        AnswerSchema([
            .init("tags", .list(AnswerSchema([
                .init("tag-display", .string, required: true),
                .init("workers", .number, required: true),
            ])), required: true),
            .init("cursor", .string),
        ])
    }
}

/// Enumerating every dispatch in the records root, one bounded page at a time
/// (ADR 016 clause 2; the 2026-08-04 `list` design, v6).
///
/// Read-only by construction, like `Status`: it holds a store, asks it
/// questions through the same unlocked read `status` uses, and has no way to
/// change anything (ADR 016 clause 7). It takes no lease, so another server's
/// live dispatch is undisturbed by being listed.
///
/// The traversal is a STATELESS KEYSET WALK, and honest about it. Each page
/// re-enumerates the current identifiers, sorts them lexically over their
/// bytes, seeks past the cursor, and decodes forward — no snapshot, no
/// server-side state, no expiry rules. Deterministic order, a cursor that
/// survives a restart because it is a value rather than a memory address, and
/// deliberately NOT exhaustive under concurrent mutation: a record created or
/// removed mid-traversal may or may not appear, and a caller whose decision
/// depends on having seen everything restarts the traversal. Within one
/// page-walk no page rescans an earlier page's ground — full traversal is one
/// decode per record, not one scan per page.
public struct Listing: Sendable {
    /// The caller asked for something that cannot be done, and nothing
    /// happened. Distinct from a fault, which is cowork failing to answer a
    /// fair question.
    public enum Refused: Error, Equatable, Sendable {
        /// The token is not a continuation this root minted: malformed,
        /// truncated, tampered, the wrong version, or minted against another
        /// root. Refused by name — never answered by quietly starting again at
        /// the beginning, and never by quietly narrowing the traversal to
        /// wherever the damaged token happened to point. Both wrong answers
        /// are silent, which is why the refusal has a name to branch on.
        case cursorInvalid(String)
        /// A page of zero or fewer rows. Answered literally it returns no rows
        /// and a cursor — the non-progressing stall the design ruled out;
        /// answered leniently it returns a page the caller did not ask for —
        /// the silent degradation ADR 016 clause 4 forbids. There is no third
        /// answer, so it is refused.
        case pageSizeInvalid(Int)
    }

    /// One page: its rows and, ONLY when more remain, the continuation that
    /// resumes after the last row returned. The cursor's absence is how a
    /// traversal ends.
    public struct Page: Equatable, Sendable {
        public let rows: [DispatchRow]
        public let nextCursor: String?
    }

    /// One FILTERED page (the 2026-08-05 list-filtering design, v4). Its own
    /// type rather than a widened `Page`, because the two make different
    /// promises: a filtered page may legitimately carry zero rows WITH a
    /// continuation — the shape the unfiltered contract forbids — and it owes
    /// the caller the proof, `advancedThisPage`, that the empty page is
    /// progress and not the old stall.
    public struct FilteredPage: Equatable, Sendable {
        /// One row and what the filter established about it. `unknownFields`
        /// is `nil` for a confirmed match; for a candidate whose membership
        /// cowork could not establish it names exactly the requested
        /// predicates that had no answer, in the frozen canonical field
        /// order.
        public struct Row: Equatable, Sendable {
            public let row: DispatchRow
            public let unknownFields: [ListFilter.Field]?

            /// The row's lines plus, only when membership is unknown, the
            /// filtering vocabulary: `filter-membership: unknown` and the
            /// bounded `filter-unknown-fields` list. Damage lines stay —
            /// what broke and what that meant for THIS query are different
            /// facts, and the combination is the useful one.
            public var rendered: String { answer.text }

            public var answer: Answer {
                guard let unknownFields else { return row.answer }
                // ONE `exact` string and not a list, because the text spells it
                // as one comma-separated value and the two views may not
                // disagree about what a field is.
                return Answer(row.answer.entries + [
                    .field("filter-membership", .exact("unknown")),
                    .field("filter-unknown-fields",
                           .exact(unknownFields.map(\.rawValue).joined(separator: ","))),
                ])
            }
        }

        public let rows: [Row]
        public let nextCursor: String?
        /// How many candidates the cursor actually CROSSED on this page: a
        /// definitively false candidate discarded and passed, or a row
        /// appended. NOT an examination count — a candidate decoded and
        /// evaluated but left before the cursor because its row did not fit
        /// is real work and no progress, and counting it would assert
        /// progress that had not happened. Page-local evidence, never a
        /// traversal total.
        public let advancedThisPage: Int
        /// How many CONFIRMED matches this page appended. A candidate whose
        /// membership cowork could not establish is a row and not a match: it
        /// says so in its own `filter-membership` line, and counting it here
        /// would let a page of damaged records answer a live question with a
        /// number. Stated even when it is zero — that zero, beside
        /// `examinedThisPage` and `moreRemain`, is what stops an empty page
        /// being read as an empty store.
        public let matchedThisPage: Int
        /// How many candidates this call decoded or began evaluating, matched
        /// or not. What the examination ceiling bounds, and the honest measure
        /// of how much ground one answer actually covers.
        public let examinedThisPage: Int
        /// Whether candidates remain past this page. The same fact the
        /// cursor's presence carries, said in a word — because a reader
        /// deciding whether "nothing matched" is final should not have to
        /// infer it from the presence of an opaque token.
        public let moreRemain: Bool
    }

    /// One page of the human grouping labels carried by currently live
    /// workers. It is deliberately a separate projection from `Page`: a
    /// worker may carry several tags, while one tag may belong to several
    /// workers, so neither one can honestly be smuggled into the other's
    /// cursor grammar.
    public struct TagsPage: Equatable, Sendable {
        public struct Row: Equatable, Sendable {
            /// The tag's safe display form and the number of live workers
            /// carrying it. The exact raw spelling stays in the record and is
            /// never mistaken for a command value on a display wire.
            private let tag: RenderedField
            public let workers: Int

            public var rendered: String { answer.text }

            public var answer: Answer {
                Answer([.field("tag-display", tag.displayScalar),
                        .field("workers", .count(workers))])
            }

            fileprivate init(tag: String, workers: Int) {
                self.tag = RenderedField(tag, within: Bound.tagBytes)
                self.workers = workers
            }
        }

        public let rows: [Row]
        public let nextCursor: String?
    }

    /// Every bound in one place, so the maximum row is a number a person can
    /// add up and check against the page budget below it.
    public enum Bound {
        /// The task preview, in bytes. Below the four kilobytes the journeys
        /// treat as an outer wall, and well above what a person needs to
        /// recognise their own work — recognition is the preview's whole job;
        /// the exact text is behind `status`, where one record is read on
        /// purpose. Two tasks sharing this much opening and a byte length are
        /// returned as indistinguishable rows BY DESIGN: a tie-break invented
        /// here (a hash, say) would become a new correlator and still not
        /// distinguish duplicate invocations.
        public static let taskPreviewBytes = 2048
        /// A label, in bytes. The same ceiling the tool refuses past, so a row
        /// renders whole every label cowork admitted — and still bounds one an
        /// older build may have written under a different rule.
        public static let intentBytes = 120
        /// A tag is grouping metadata, not a second title. Each label is
        /// bounded independently, but the number of labels is deliberately
        /// guidance-led rather than capped: a genuine collaboration need can
        /// require more than the usual one or two.
        public static let tagBytes = 80
        /// A workspace path, in bytes. `PATH_MAX` is 1024 including the
        /// terminator, so a real path always fits whole — only a record
        /// carrying a path no filesystem produced is ever cut, and the row
        /// says so.
        public static let workspacePathBytes = 1024
        /// A backend name, in bytes. A configured name longer than this never
        /// loads, so the only way one reaches a reader is a record already on
        /// disk — which the row survives by cutting, because refusing the
        /// whole record over one oversized name would hide a dispatch.
        public static let backendBytes = 256
        /// The detail beside a damage code, in bytes.
        public static let detailBytes = 1024
        /// The most record-file bytes a projection will read at all.
        ///
        /// Sixteen megabytes: a defence against a pathological file, never
        /// against a large but legitimate task. Retained output is measured at
        /// ~4 KB a record and the largest task a journey plants is 2 MB, so
        /// this sits three orders of magnitude above the measured record and
        /// comfortably above any real task, while keeping the worst single
        /// read a hostile file can force well below the 64 MB nothing real
        /// ever wrote. A record under it with a huge task is an ordinary row
        /// that says it was truncated; a record over it is `unreadable` with a
        /// detail saying why — never silently skipped.
        public static let recordFileBytes: UInt64 = 16 * 1024 * 1024
        /// What one page may carry, in rendered bytes.
        ///
        /// Thirty-two kilobytes: at least eight maximum rows (a maximum row —
        /// full preview, full path, full backend — renders under 4 KB, which
        /// is what makes paging total: the budget can always afford one), and
        /// small enough that a page is always an answer rather than a dump.
        public static let pageBytes = 32 * 1024
        /// The maximum answer body for the current-tag catalogue. It shares
        /// the ordinary list budget: the catalogue is a glanceable choice of
        /// labels, never a second unbounded record dump.
        public static let tagPageBytes = pageBytes
        /// The most candidates one FILTERED call will decode and evaluate.
        ///
        /// The third bound, and the one filtering forced into existence: the
        /// row and byte budgets only advance when a row is APPENDED, so a
        /// filter matching nothing over a large root would decode every
        /// record in one call — the page bounded, the scan behind it not.
        /// This bounds DECODING AND EVALUATION only: directory enumeration
        /// and the lexical sort happen first and are the pre-existing
        /// whole-root cost the design records as named debt, unchanged by
        /// filtering.
        ///
        /// It was 256, and 256 was wrong. The walk is ordered lexically over
        /// identifier bytes, which is effectively random with respect to time,
        /// so a few live records scattered through a large store fall well
        /// past the first 256 candidates. Measured on a real store: 1,263
        /// records, three of them running, and the first page of a
        /// `state: running` filter returned zero rows and a cursor. Correct
        /// by the old rule; read by every caller as "nothing is running", and
        /// wrong as an answer.
        ///
        /// So this is now a CEILING rather than a budget: the only examination
        /// stop, reached long after the row cap, the byte budget or the
        /// candidates running out would have ended an ordinary page. A call
        /// keeps looking until it has something to say.
        ///
        /// Four thousand and ninety-six, from the cost the bound actually
        /// guards. On that same store: enumerating 1,263 directories takes
        /// 1 ms, `stat`ing them all 2 ms, and decoding 256 records 14 ms — so
        /// decoding the whole store is about 70 ms, and 4,096 decodes is
        /// roughly a fifth of a second. That is the worst a single call can
        /// cost over a store three times the size of any seen in practice,
        /// and it is well inside what a caller waits for one answer. A root
        /// larger still is paged rather than swallowed, which is what the
        /// ceiling is for.
        public static let examinationCeiling = 4096
    }

    private let records: FileSystemDispatchRecords
    /// What the cursor names as "this root". The path with intermediate
    /// symlinks resolved, so every process serving the same configured root
    /// spells it identically — the final component is guaranteed real because
    /// startup refuses a symlinked root before this type is ever constructed.
    private let rootIdentity: String

    /// The epoch this run holds, when it holds one — compared against a
    /// record's owner and never written. `nil` reads every record as somebody
    /// else's, which is what a reader with no run of its own can honestly say.
    private let owner: Epoch?

    public init(records: FileSystemDispatchRecords, owner: Epoch? = nil) {
        self.records = records
        self.owner = owner
        rootIdentity = records.rootDirectory.standardizedFileURL
            .resolvingSymlinksInPath().path
    }

    // MARK: The walk

    public func page(after token: String? = nil, maxRows: Int? = nil) throws -> Page {
        if let maxRows, maxRows < 1 {
            throw Refused.pageSizeInvalid(maxRows)
        }
        let resumeAfter = try token.map(resumePoint(of:))

        // Enumerate, validate, sort, seek: the whole positional story.
        // `identifiers()` returns whatever a directory in the root is called
        // and validates nothing, so validation happens HERE, before a name can
        // become a row — a 255-byte directory name carried into `id` would
        // defeat the page bound through the one field the row table declares
        // fixed. A name that is not `d_` + UUID is not a dispatch, and is
        // skipped exactly as a hidden name is (design decision 3).
        var candidates = try records.identifiers()
            .filter { Self.isDispatchIdentifier($0.value) }
        // Lexical over the identifier's BYTES — not a locale's alphabet, not
        // case folding, not hexadecimal value. Identifiers are opaque and the
        // order carries no chronology; bytes are the one order every process
        // over this root computes identically.
        candidates.sort { Self.precedesByBytes($0.value, $1.value) }
        if let resumeAfter {
            // Strictly after the cursor's identifier. Position is resolved by
            // comparison, never by finding the cursor row itself — a traversal
            // that had to find that record would stall the moment somebody
            // removed it.
            candidates.removeAll { !Self.precedesByBytes(resumeAfter, $0.value) }
        }

        var rows: [DispatchRow] = []
        var spentBytes = 0
        let rowCap = maxRows ?? Int.max
        var index = 0
        while index < candidates.count {
            // The row cap, checked before the next record is even decoded:
            // within one walk, one decode per record.
            if !rows.isEmpty, rows.count >= rowCap { break }
            guard let row = projected(candidates[index]) else {
                // Removed by somebody else between enumeration and the read.
                // Simply absent, exactly as the weak-consistency contract
                // says — a record another process uprooted is not a fault.
                index += 1
                continue
            }
            let cost = row.rendered.utf8.count + separatorBytes
            // The byte budget — but never at the price of the first row. The
            // budget is required to be at least one maximum row, so a bounded
            // row always fits; keeping the guard unconditional means even an
            // arithmetic mistake above degrades to a one-row page rather than
            // to the empty-page-with-a-cursor stall the design ruled out.
            if !rows.isEmpty, spentBytes + cost > Bound.pageBytes { break }
            rows.append(row)
            spentBytes += cost
            index += 1
        }

        // A continuation only while rows remain — its absence is how a
        // traversal ends. Minted from the last row RETURNED, so a retry of the
        // same cursor over an unchanged root answers with the same page.
        let more = index < candidates.count
        let nextCursor = more ? rows.last.map { mint(after: $0.id) } : nil
        return Page(rows: rows, nextCursor: nextCursor)
    }

    /// `"\n\n"` between rendered rows: what the budget charges per row beyond
    /// its own bytes.
    private let separatorBytes = 2

    // MARK: The filtered walk (the 2026-08-05 list-filtering design, v4)

    /// The same stateless keyset walk, narrowed by `filter` — same
    /// enumeration, same sort, same seek, one decode per candidate — plus the
    /// two things a filter forces: a third budget and observable progress.
    ///
    /// A filtered call KEEPS EXAMINING UNTIL IT HAS SOMETHING TO SAY. It ends
    /// on the row cap, on the page byte budget, when the candidates run out,
    /// or — and only then — at the examination ceiling, which bounds how many
    /// candidates one call will decode and evaluate because the row and byte
    /// budgets only move when a row is appended and a filter matching nothing
    /// would otherwise decode an unbounded root in one call.
    ///
    /// The ceiling's consequence is the shape the unfiltered contract forbids:
    /// a page of zero rows WITH a cursor. That is the ceiling and not a stall,
    /// and the page says so three ways — `matchedThisPage` states the zero,
    /// `examinedThisPage` says how much ground the call actually covered, and
    /// `advancedThisPage` counts the candidates the cursor crossed — so no
    /// caller can read an empty page as an empty store.
    public func filteredPage(_ filter: ListFilter, after token: String? = nil,
                             maxRows: Int? = nil) throws -> FilteredPage {
        if let maxRows, maxRows < 1 {
            throw Refused.pageSizeInvalid(maxRows)
        }
        let resumeAfter = try token.map { try filteredResumePoint(of: $0, under: filter) }

        // Enumerate, validate, sort, seek: identical to the unfiltered walk,
        // deliberately — filtering adds no second enumeration or sort pass,
        // it narrows what the one walk appends.
        var candidates = try records.identifiers()
            .filter { Self.isDispatchIdentifier($0.value) }
        // An exact identifier is a question about one known record, not a
        // request to spend the filtered walk's finite examination budget
        // discarding unrelated history before reaching it. Keep comparison in
        // ListFilter so its pinned byte-exact semantics remain the one rule.
        if filter.id != nil {
            candidates.removeAll { filter.excludesByIdentifier($0.value) }
        }
        candidates.sort { Self.precedesByBytes($0.value, $1.value) }
        if let resumeAfter {
            candidates.removeAll { !Self.precedesByBytes(resumeAfter, $0.value) }
        }

        var rows: [FilteredPage.Row] = []
        var spentBytes = 0
        // Candidates this call decoded or began evaluating — every attempt
        // charges it, matched or not, damaged or vanished, because the work
        // it bounds is the attempt and not the outcome.
        var examined = 0
        // Candidates the OUTPUT cursor has actually crossed. Diverges from
        // `examined` exactly once: a row that did not fit the page stays
        // before the cursor, examined and not advanced.
        var advanced = 0
        // Confirmed matches appended to THIS page. Stated even when it is
        // zero, because "zero matched here" and "nothing matches anywhere"
        // are different answers and an empty rows array says neither.
        var matched = 0
        // Where the continuation resumes from: the last candidate crossed —
        // discarded as definitively false, or appended. Never a candidate
        // merely examined.
        var lastCrossed: String?
        let rowCap = maxRows ?? Int.max
        var index = 0
        walk: while index < candidates.count {
            if !rows.isEmpty, rows.count >= rowCap { break }
            // The ONLY examination stop, and deliberately not a soft one: a
            // rule that also stopped once the page had rows would return the
            // first match and leave the rest of a scattered handful behind,
            // which is the same wrong answer in a smaller size.
            if examined >= Bound.examinationCeiling { break }
            let candidate = candidates[index]

            // The identifier predicate is decided from the validated
            // directory name, before the record is read at all: known false
            // dominates unknown, so a mismatching id excludes even a damaged
            // candidate without a decode ever happening.
            if filter.excludesByIdentifier(candidate.value) {
                examined += 1
                advanced += 1
                lastCrossed = candidate.value
                index += 1
                continue
            }

            examined += 1
            let membership: ListFilter.Membership
            let row: DispatchRow
            switch examine(candidate) {
            case .vanished:
                // Removed by somebody else between enumeration and the read:
                // simply absent, exactly as the weak-consistency contract
                // says. The attempt cost a stat, so it charged the budget; it
                // crossed nothing, because there is nothing to cross.
                index += 1
                continue
            case let .whole(record):
                membership = filter.membership(of: record)
                row = DispatchRow(id: candidate.value, kind: .dispatch(facts(of: record)))
            case let .damaged(code, detail):
                membership = filter.membership(ofDamagedCandidate: candidate.value)
                row = DispatchRow(id: candidate.value, kind: .damaged(code, detail))
            }

            switch membership {
            case .excluded:
                // Definitively false: discarded AND crossed. This is the one
                // move the unfiltered walk never makes, and the whole reason
                // progress needs its own count.
                advanced += 1
                lastCrossed = candidate.value
                index += 1
            case .confirmed, .unknown:
                var unknownFields: [ListFilter.Field]? = nil
                if case let .unknown(fields) = membership { unknownFields = fields }
                let filtered = FilteredPage.Row(row: row, unknownFields: unknownFields)
                let cost = filtered.rendered.utf8.count + separatorBytes
                // The byte budget, with the shipped first-row guarantee. A
                // row that does not fit is left BEFORE the cursor: examined,
                // not crossed, not counted — an unknown row in particular is
                // progress only once APPENDED, which is what lets an
                // all-damaged root degenerate into the unfiltered case
                // instead of into a fight between two budgets.
                if !rows.isEmpty, spentBytes + cost > Bound.pageBytes { break walk }
                rows.append(filtered)
                // CONFIRMED only. A candidate cowork could not decide about is
                // a row on the page and says so in its own lines; counting it
                // here would let a page of damage answer "what is running?"
                // with a number.
                if unknownFields == nil { matched += 1 }
                spentBytes += cost
                advanced += 1
                lastCrossed = candidate.value
                index += 1
            }
        }

        // A continuation only while candidates remain, minted from the last
        // candidate CROSSED — not the last appended row, because on a
        // filtered walk the ground provably covered can extend past the last
        // row returned.
        let more = index < candidates.count
        let nextCursor = more
            ? lastCrossed.map { mintFiltered(after: $0, under: filter) }
            : nil
        return FilteredPage(rows: rows, nextCursor: nextCursor, advancedThisPage: advanced,
                            matchedThisPage: matched, examinedThisPage: examined,
                            moreRemain: more)
    }

//: @use-case:dispatch.tags.can_be_discovered_and_filtered_as_current_groups
    // MARK: The current tag catalogue

    /// The distinct tags carried by non-terminal workers in one requested
    /// scope. A tag is counted once per worker even if damaged historical data
    /// happened to repeat it. Terminal work is deliberately absent: it cannot
    /// help a caller choose the label to share with work happening now.
    ///
    /// The store has no tag index, so one catalogue read examines the current
    /// record set. That keeps tags ordinary dispatch metadata rather than a
    /// second mutable store that could drift from it; pagination bounds the
    /// answer body, while a caller that needs an exhaustive historical audit
    /// uses `list` instead.
    public func currentTags(sessionRoot: String? = nil, after token: String? = nil,
                            maxRows: Int? = nil) throws -> TagsPage {
        if let maxRows, maxRows < 1 {
            throw Refused.pageSizeInvalid(maxRows)
        }
        let resumeAfter = try token.map { try tagResumePoint(of: $0, sessionRoot: sessionRoot) }

        struct Aggregate {
            let tag: String
            var workers: Int
        }
        var grouped: [Data: Aggregate] = [:]
        for candidate in try records.identifiers() where Self.isDispatchIdentifier(candidate.value) {
            guard case let .whole(record) = examine(candidate), !record.state.isTerminal else { continue }
            if let sessionRoot {
                guard let recordRoot = record.lineage?.root,
                      recordRoot.utf8.elementsEqual(sessionRoot.utf8) else { continue }
            }
            // New records are prevented from repeating a tag. This dedupe is
            // still necessary for a future or old writer, because the count
            // says how many workers carry a label, never how many copies an
            // individual record happened to write down.
            var seenHere = Set<Data>()
            for tag in record.tags {
                let exactBytes = Data(tag.utf8)
                guard seenHere.insert(exactBytes).inserted else { continue }
                if var aggregate = grouped[exactBytes] {
                    aggregate.workers += 1
                    grouped[exactBytes] = aggregate
                } else {
                    grouped[exactBytes] = Aggregate(tag: tag, workers: 1)
                }
            }
        }

        var tags = grouped.values.sorted { Self.precedesByBytes($0.tag, $1.tag) }
        if let resumeAfter {
            tags.removeAll { !Self.precedesByBytes(resumeAfter, $0.tag) }
        }

        var rows: [TagsPage.Row] = []
        var spentBytes = 0
        let rowCap = maxRows ?? Int.max
        var index = 0
        while index < tags.count {
            if !rows.isEmpty, rows.count >= rowCap { break }
            let row = TagsPage.Row(tag: tags[index].tag, workers: tags[index].workers)
            let cost = row.rendered.utf8.count + separatorBytes
            if !rows.isEmpty, spentBytes + cost > Bound.tagPageBytes { break }
            rows.append(row)
            spentBytes += cost
            index += 1
        }

        let more = index < tags.count
        let nextCursor = more ? rows.last.map { _ in
            mintTag(after: tags[index - 1].tag, sessionRoot: sessionRoot)
        } : nil
        return TagsPage(rows: rows, nextCursor: nextCursor)
    }
//: @use-case:end dispatch.tags.can_be_discovered_and_filtered_as_current_groups

    // MARK: One candidate, one row

    /// What one enumeration name came to when its record was read: gone,
    /// whole, or damaged in a way the row vocabulary names. The RAW record
    /// travels here on purpose — the filtered walk evaluates predicates
    /// against what the caller wrote, never against the escaped rendering,
    /// so the examination has to see the record before it becomes a row.
    private enum ExaminedCandidate {
        case vanished
        case whole(DispatchRecord)
        case damaged(DispatchRow.Damage, DispatchRow.DamageDetail)
    }

    /// What the reader does with what is on disk — the whole of the tolerance
    /// story. `nil` only for a candidate that stopped existing; everything
    /// else is a row, tagged when it must be.
    private func projected(_ id: DispatchID) -> DispatchRow? {
        switch examine(id) {
        case .vanished:
            return nil
        case let .whole(record):
            return DispatchRow(id: id.value, kind: .dispatch(facts(of: record)))
        case let .damaged(code, detail):
            return DispatchRow(id: id.value, kind: .damaged(code, detail))
        }
    }

    private func examine(_ id: DispatchID) -> ExaminedCandidate {
        let manager = FileManager.default
        let file = records.recordFile(of: id)

        guard manager.fileExists(atPath: file.path) else {
            // No record file. Either the directory is reserved and the record
            // is not installed yet — a state, not damage in the ordinary
            // sense, but carried on the error field so a caller can branch on
            // "nothing to read yet" — or the whole dispatch was removed since
            // enumeration, which is an absence and not a row.
            guard manager.fileExists(atPath: records.dispatchDirectory(of: id).path) else {
                return .vanished
            }
            return .damaged(.initialising, .reservedNotInstalled)
        }

        // The pre-decode limit, measured from the file's own metadata so the
        // pathological bytes are never read at all. `unreadable`, not
        // `undecodable`: nothing about such a file need be malformed, and
        // describing damage that is not there sends a person after the wrong
        // problem (design decision 1).
        if let attributes = try? manager.attributesOfItem(atPath: file.path),
           let size = (attributes[.size] as? NSNumber)?.uint64Value,
           size > Bound.recordFileBytes {
            return .damaged(.unreadable, .overProjectionLimit(
                bytes: size, limit: Bound.recordFileBytes))
        }

        // The OPEN is checked apart from the decode, because the two tags send
        // a person after different problems: this one is usually a permission.
        guard manager.isReadableFile(atPath: file.path) else {
            return .damaged(.unreadable, .couldNotBeOpened)
        }

        do {
            // The same unlocked read `status` uses, marker-joined and all: one
            // reader decides what a record means, and this read takes nothing
            // another process could be disturbed by.
            guard let record = try records.record(id) else { return .vanished }
            return .whole(record)
        } catch {
            // A FIXED detail, deliberately not the underlying description: a
            // decoder quotes the value it could not use, so a raw error here
            // would carry the offending bytes into the row and recreate the
            // unbounded-row dead end through the error path. The closed
            // `DamageDetail` type is what makes the discipline structural.
            return .damaged(.undecodable, .doesNotRebuild)
        }
    }

    /// The one place raw record text meets the renderer — each field exactly
    /// once, at row construction. One mechanism, not two: the first slice's
    /// newline flattening is retired here, because a newline is in the escape
    /// profile now and two overlapping sanitisers is how a character slips
    /// between them. The forge guarantee (one record, one row) is unchanged;
    /// a newline's rendering changed from a space to a visible `\u{A}`.
    private func facts(of record: DispatchRecord) -> DispatchRow.Facts {
        DispatchRow.Facts(
            backend: RenderedField(record.backend, within: Bound.backendBytes),
            state: record.state.rawValue,
            generation: record.generation.value,
            verdict: record.verdict.map { "\($0.state.rawValue) (\($0.strength.rawValue))" },
            containment: record.containment.rawValue,
            settlement: record.settlement.rawValue,
            persistence: (records.isProven(record) ? Persistence.committed
                                                   : Persistence.uncertain).rawValue,
            task: RenderedField(record.task, within: Bound.taskPreviewBytes),
            // Bounded by the same renderer the task goes through, at the ceiling
            // the tool already refuses past. A label that fits by construction is
            // still rendered through the bound rather than trusted: what is on
            // disk was written by a build whose ceiling may not have been this
            // one, and a row is not the place to find that out.
            intent: record.intent.map { RenderedField($0, within: Bound.intentBytes) },
            origin: record.origin,
            worker: record.worker,
            tags: record.tags.map { RenderedField($0, within: Bound.tagBytes) },
            taskBytes: record.task.utf8.count,
            workspace: record.workspace.map {
                RenderedField($0.path, within: Bound.workspacePathBytes)
            },
            teardown: teardownWord(of: record))
    }

    /// The bounded teardown word, or `nil` for the undeclared record — a
    /// caller scanning a fleet reads which directories are gone without
    /// opening a record, and the WHY stays behind `status`.
    private func teardownWord(of record: DispatchRecord) -> String? {
        guard record.teardown != nil else { return nil }
        if let fact = record.teardownFact {
            // Stage zero alone: a teardown that BEGAN and has reported
            // nothing. `held` here said a directory was being kept on purpose
            // while it was in the middle of being deleted, which is the
            // opposite claim; the row now says which of the two things a
            // started stage means, on the same rule `status` uses.
            if fact.hook == nil, fact.reclaim == nil {
                return ownedByThisRun(record) ? "running" : "started-not-resumed"
            }
            // The hook stage's fault QUALIFIES the word, on the `verdict`
            // field's own grammar in this file — a headline word and the
            // parenthesised qualifier that says what it is worth. The
            // directory's fate is unchanged and still the headline; what
            // changes is that a caller's cleanup which never ran can no longer
            // read as an unqualified success (ADR 027 clause 8).
            let qualifier = fact.hook?.fault != nil ? " (hook_fault)" : ""
            switch fact.reclaim {
            case .removed, .alreadyAbsent: return "reclaimed" + qualifier
            // A stage-one fault that held the reclaim — a stored declaration
            // cowork could not run — keeps its directory, so it keeps the held
            // word, qualified. Absent it would read as a dispatch that
            // declared no teardown at all.
            case .none where fact.hook?.fault != nil: return "held" + qualifier
            // A fact whose reclaim was refused, or that never reached one, is
            // neither of the two renderer-owned words; the detail is
            // `status`'s to carry.
            default: return nil
            }
        }
        guard record.state.isTerminal else { return nil }
        return "held"
    }

    /// Whether this run is the one that owns the record. False when either
    /// side has no epoch: a reader that cannot say the work is its own must
    /// not report anything as still happening.
    private func ownedByThisRun(_ record: DispatchRecord) -> Bool {
        owner != nil && record.owner == owner
    }

    // MARK: The cursor

    /// The token's fields, newline-joined and base64url-coded so the wire
    /// carries one word: a version, this root's identity, and the identifier
    /// the page ended on. No secret and no MAC, and not CALLED
    /// integrity-protected: every field is independently validated instead,
    /// and tampering can only change where a caller resumes — which the
    /// weak-consistency contract already permits. A persistent key would be
    /// durable state with its own permissions, rotation and multi-process
    /// story, and it would buy nothing this threat model needs.
    private static let cursorVersion = "cw-list-1"
    /// The filtered continuation's own version word. Its own, deliberately:
    /// an unfiltered token and a filtered one answer different questions, and
    /// a version they shared would let one resume the other by accident.
    private static let filteredCursorVersion = "cw-list-f1"
    /// `tags` has its own cursor grammar: it resumes after a label rather than
    /// after a worker identifier, and cannot be mistaken for either list walk.
    private static let tagCursorVersion = "cw-tags-1"

    private func mint(after identifier: String) -> String {
        Self.base64URL("\(Self.cursorVersion)\n\(rootIdentity)\n\(identifier)")
    }

    /// The filtered continuation: the filtered version word, this root, the
    /// last candidate crossed, and the canonical filter FINGERPRINT — a
    /// digest, never the filter's text, because a token lands in every log a
    /// caller keeps. The fingerprint is what binds a position to its
    /// question: resuming a position under a different filter silently skips
    /// earlier matches, and nothing on the wire would say so.
    private func mintFiltered(after identifier: String, under filter: ListFilter) -> String {
        Self.base64URL("\(Self.filteredCursorVersion)\n\(rootIdentity)\n\(identifier)\n"
            + filter.fingerprint)
    }

    private func mintTag(after tag: String, sessionRoot: String?) -> String {
        // The tag itself may contain a newline. Its inner base64url form keeps
        // the outer cursor's fixed line grammar unambiguous without claiming
        // base64 is secrecy — a caller can already ask this catalogue to see
        // the same label.
        let scope = sessionRoot.map { "session:\($0)" } ?? "global"
        return Self.base64URL("\(Self.tagCursorVersion)\n\(rootIdentity)\n\(scope)\n"
            + Self.base64URL(tag))
    }

    private func tagResumePoint(of token: String, sessionRoot: String?) throws -> String {
        guard let decoded = Self.fromBase64URL(token) else {
            throw Refused.cursorInvalid(
                "the token does not decode into a continuation cowork mints")
        }
        let fields = decoded.split(separator: "\n", omittingEmptySubsequences: false)
        guard fields.count == 4 else {
            throw Refused.cursorInvalid(
                "the token does not carry the four fields a tag continuation has")
        }
        guard String(fields[0]) == Self.tagCursorVersion else {
            throw Refused.cursorInvalid(
                "the token was minted by a build whose tag continuations this one does not read")
        }
        guard String(fields[1]) == rootIdentity else {
            throw Refused.cursorInvalid(
                "the token was minted against a different records root")
        }
        let expectedScope = sessionRoot.map { "session:\($0)" } ?? "global"
        guard String(fields[2]) == expectedScope else {
            throw Refused.cursorInvalid(
                "the token was minted under a different scope; a continuation resumes only that scope")
        }
        guard let tag = Self.fromBase64URL(String(fields[3])) else {
            throw Refused.cursorInvalid(
                "the token does not end on a tag cowork can resume after")
        }
        return tag
    }

    /// The identifier a valid FILTERED token resumes after — valid meaning
    /// this root, this build's filtered version, a real identifier, and a
    /// fingerprint equal to the fingerprint of the filter this call carries.
    /// Anything else is `cursorInvalid`, by the name the tool already
    /// refuses with.
    private func filteredResumePoint(of token: String, under filter: ListFilter)
        throws -> String {
        guard let decoded = Self.fromBase64URL(token) else {
            throw Refused.cursorInvalid(
                "the token does not decode into a continuation cowork mints")
        }
        let fields = decoded.split(separator: "\n", omittingEmptySubsequences: false)
        if fields.count == 3, String(fields[0]) == Self.cursorVersion {
            // An unfiltered continuation under a filtered call is a narrowing
            // nothing announced: matches behind the position would silently
            // never have been considered under this filter.
            throw Refused.cursorInvalid(
                "the token was minted without a filter; a filtered traversal "
                + "resumes only a continuation carrying its own question")
        }
        guard fields.count == 4 else {
            throw Refused.cursorInvalid(
                "the token does not carry the four fields a filtered continuation has")
        }
        guard String(fields[0]) == Self.filteredCursorVersion else {
            throw Refused.cursorInvalid(
                "the token was minted by a build whose continuations this one does not read")
        }
        guard String(fields[1]) == rootIdentity else {
            throw Refused.cursorInvalid(
                "the token was minted against a different records root")
        }
        let identifier = String(fields[2])
        guard Self.isDispatchIdentifier(identifier) else {
            throw Refused.cursorInvalid(
                "the token does not end on a dispatch identifier")
        }
        guard String(fields[3]) == filter.fingerprint else {
            throw Refused.cursorInvalid(
                "the token was minted under a different question; a continuation "
                + "resumes only the filter it was minted under")
        }
        return identifier
    }

    /// The identifier a valid token resumes after — or `cursorInvalid`, by
    /// name, with the reason. Every failure is the same refusal: a caller can
    /// branch on the name without reading English.
    private func resumePoint(of token: String) throws -> String {
        guard let decoded = Self.fromBase64URL(token) else {
            throw Refused.cursorInvalid(
                "the token does not decode into a continuation cowork mints")
        }
        let fields = decoded.split(separator: "\n", omittingEmptySubsequences: false)
        if let version = fields.first, String(version) == Self.filteredCursorVersion {
            // A filtered continuation resumed without its filter is a
            // widening nothing announced — refused by name, exactly as the
            // narrowing is on the other side.
            throw Refused.cursorInvalid(
                "the token was minted under a filter; resume it with the same filter")
        }
        guard fields.count == 3 else {
            throw Refused.cursorInvalid(
                "the token does not carry the three fields a continuation has")
        }
        guard String(fields[0]) == Self.cursorVersion else {
            throw Refused.cursorInvalid(
                "the token was minted by a build whose continuations this one does not read")
        }
        guard String(fields[1]) == rootIdentity else {
            throw Refused.cursorInvalid(
                "the token was minted against a different records root")
        }
        let identifier = String(fields[2])
        guard Self.isDispatchIdentifier(identifier) else {
            throw Refused.cursorInvalid(
                "the token does not end on a dispatch identifier")
        }
        return identifier
    }

    // MARK: Small tools

    /// Whether this name could be an identifier cowork minted: `d_`, then a
    /// UUID — 38 bytes exactly, either case, because cowork's own are
    /// uppercase (`UUID().uuidString`) and nothing forbids lower.
    static func isDispatchIdentifier(_ name: String) -> Bool {
        guard name.utf8.count == 38, name.hasPrefix("d_") else { return false }
        return UUID(uuidString: String(name.dropFirst(2))) != nil
    }

    /// Lexical over BYTES: the one order every locale, every process and every
    /// restart computes identically over an opaque identifier.
    static func precedesByBytes(_ a: String, _ b: String) -> Bool {
        a.utf8.lexicographicallyPrecedes(b.utf8)
    }

    /// Base64 with the URL-safe alphabet and no padding: a token that travels
    /// as one word through JSON, shells and logs without an escape in sight.
    private static func base64URL(_ text: String) -> String {
        Data(text.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func fromBase64URL(_ token: String) -> String? {
        var base64 = token
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64.append("=") }
        guard let data = Data(base64Encoded: base64) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
