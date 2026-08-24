import CryptoKit
import Foundation

/// What a caller may narrow a listing by (the 2026-08-05 list-filtering
/// design, v4): one typed value, used identically three times — validated
/// here, evaluated per candidate, and canonically fingerprinted into the
/// cursor. One value rather than a dictionary re-read at each site, because
/// three readings of the same arguments are three chances to disagree.
///
/// The operator table is FROZEN per field, no clever inference:
///
///     id         exact
///     state      exact, from a CLOSED vocabulary — a spelling outside it is
///                a question cowork cannot answer, and is refused
///     backend    exact, from an OPEN one — `list` covers the whole root, and
///                a backend absent from today's configuration is ordinary
///                history, not a malformed question
///     task       canonical caseless CONTAINS, over the RAW task
///     workspace  exact, with explicit null semantics for "none applied"
///     tag        exact membership in the persisted worker tags
///
/// Exact means the persisted value's UTF-8 BYTES — not Swift's canonical-
/// equivalence `==`, not case folding, and never filesystem identity. Only
/// the task predicate is transformed, and the transform is a pinned,
/// locale-independent canonical caseless profile: NFD, full Unicode case
/// folding, NFD again. ASCII lowercasing is wrong for every non-ASCII task,
/// and the machine's locale would make the same filter mean different things
/// on two hosts.
public struct ListFilter: Equatable, Sendable {
    /// The declared predicate fields, in the FROZEN canonical order the wire
    /// renders `filter-unknown-fields` in. The order is part of the contract:
    /// a deterministic list is one a caller can compare, and the argument
    /// arrival order is an accident of transport.
    public enum Field: String, CaseIterable, Equatable, Sendable {
        case id, state, backend, task, workspace, tag
        /// The `scope` argument's predicate, appended rather than inserted: the
        /// six above keep the positions they were frozen in, so a reader
        /// comparing two `filter-unknown-fields` lines across builds is
        /// comparing the same order.
        ///
        /// It is the one predicate whose VALUE no caller supplies — the caller
        /// says `session` or `global` and cowork supplies the lineage root
        /// behind it, which is what keeps ADR 015 clause 2 true.
        case scope
    }

    /// The three shapes a workspace restriction takes. Three, not two: an
    /// omitted key restricts nothing, explicit null means only records whose
    /// workspace is ESTABLISHED absent, and a string is an exact path — the
    /// same discrimination `dispatch` already draws, where absence must never
    /// be read as the widest value. A Swift `String?` would collapse the
    /// first two, which is the bug the design names by line number.
    public enum Workspace: Equatable, Sendable {
        case any
        case none
        case exact(String)
    }

    /// What one candidate came to under this filter. Three-valued, because a
    /// damaged record has no answer to most questions and cowork never states
    /// what it has not established: any predicate known false excludes; all
    /// true is an ordinary row; no false plus at least one unknown is
    /// included and tagged.
    public enum Membership: Equatable, Sendable {
        case excluded
        case confirmed
        /// The requested predicates that had no answer, in `Field`'s frozen
        /// canonical order, duplicate-free. Only REQUESTED ones: a record
        /// whose task is unreadable too is not reported for it when nobody
        /// asked about the task.
        case unknown([Field])
    }

    /// The caller asked a question cowork cannot answer, and nothing was
    /// scanned. ADR 016 clause 4: answering a malformed question with a
    /// well-formed empty page would conceal the typo inside an honest-looking
    /// success.
    public enum Refusal: Error, Equatable, Sendable {
        /// A raw filter value over its byte bound — refused before any
        /// folding or scanning spends work on it, so the request itself
        /// cannot become the resource attack.
        case oversized(Field, bytes: Int, limit: Int)
        /// A spelling outside the closed lifecycle vocabulary. `runing` is
        /// not a state that matches nothing; it is a question that means
        /// nothing.
        case stateOutsideVocabulary(String)
        /// A value that is not `d_` plus a UUID. An identifier cowork could
        /// never have minted is refused by its own syntax, not answered with
        /// an empty page that conceals the malformation.
        case identifierMalformed(String)
        /// An empty backend name is not a backend identifier. The OPEN
        /// vocabulary is refused only by syntax and bounds, never by
        /// membership in today's configuration.
        case backendEmpty
        /// `contains("")` matches everything, so an empty task needle would
        /// silently mean "no filter" — the degradation ADR 016 clause 4
        /// forbids, wearing the costume of a successful call.
        case taskEmpty
        /// A nonempty needle whose canonical caseless form is empty would
        /// degenerate to `contains("")` the same way, so it is refused before
        /// fingerprinting rather than honoured.
        case taskFoldsToNothing
        /// The folded needle's own byte bound — folding can expand, and a
        /// count of raw bytes alone would let expansion bypass the request
        /// bound.
        case taskOversizedAfterFolding(bytes: Int, limit: Int)
        /// A tag filter is exact metadata, so a blank value can only be a
        /// malformed question, never a useful grouping.
        case tagBlank

        /// The sentence a caller reads. Deliberately never the stray-key
        /// refusal's words: these are DECLARED arguments whose VALUES cowork
        /// cannot answer, which is a different contract.
        public var message: String {
            switch self {
            case let .oversized(field, bytes, limit):
                "a \(field.rawValue) filter of \(bytes) bytes is over the "
                    + "\(limit)-byte bound; the question must stay bounded "
                    + "before any record is read"
            case let .stateOutsideVocabulary(spelling):
                "`\(spelling)` is not a lifecycle state; state filters by the "
                    + "closed vocabulary "
                    + DispatchState.allCases.map(\.rawValue).joined(separator: ", ")
            case let .identifierMalformed(spelling):
                "`\(spelling)` is not a dispatch identifier: cowork mints "
                    + "`d_` and a UUID, 38 bytes exactly"
            case .backendEmpty:
                "an empty backend name is not a backend identifier"
            case .taskEmpty:
                "an empty task filter would match every record, silently "
                    + "meaning no filter at all; it is refused rather than honoured"
            case .taskFoldsToNothing:
                "the task filter folds to nothing under the matching profile "
                    + "and would match every record; it is refused like the "
                    + "empty needle it becomes"
            case let .taskOversizedAfterFolding(bytes, limit):
                "the task filter folds to \(bytes) bytes, over the "
                    + "\(limit)-byte bound the transformed needle may be"
            case .tagBlank:
                "a blank tag cannot group a worker; omit tag to list every dispatch"
            }
        }
    }

    /// The raw input bounds, in UTF-8 bytes, checked BEFORE any
    /// transformation. Backend and workspace reuse the row bounds — a filter
    /// value longer than the field it compares against can never match, so a
    /// larger allowance would only buy work.
    public enum Bound {
        /// An identifier is 38 bytes; anything past this is not a near-miss
        /// worth echoing, it is a payload.
        public static let idBytes = 256
        /// The longest state spelling is nine ASCII bytes; this bound only
        /// exists so a refusal never quotes a payload back.
        public static let stateBytes = 64
        public static let backendBytes = Listing.Bound.backendBytes
        public static let workspacePathBytes = Listing.Bound.workspacePathBytes
        /// The task needle. A needle is words somebody remembers typing, not
        /// a document; the preview bound is already generous for that.
        public static let taskBytes = 2048
        /// The needle AFTER folding and normalisation. Full case folding
        /// expands by at most three scalars per scalar, so this is the
        /// ceiling honest inputs stay under and hostile expansion hits.
        public static let foldedTaskBytes = taskBytes * 3
        public static let tagBytes = Listing.Bound.tagBytes
    }

    /// The pinned matching profile, named by algorithm AND Unicode data
    /// version (round 3): canonical decomposition around full case folding.
    /// It travels in the fingerprint, so a cursor minted under one profile is
    /// refused by a build matching under another rather than resumed with
    /// silently changed semantics.
    public static let matchingProfile =
        "canonical-caseless-v1/nfd.fullfold.nfd/unicode-\(CaseFolding.unicodeDataVersion)"

    public let id: String?
    /// Validated against the closed vocabulary, kept as the exact spelling —
    /// which the vocabulary guarantees is also the persisted `rawValue`.
    public let state: String?
    public let backend: String?
    /// The needle exactly as the caller spelt it. Evaluation and
    /// fingerprinting use `foldedTask`; this is kept for the refusal path and
    /// for equality, never compared raw against any record.
    public let task: String?
    /// The canonical caseless form of `task`, as UTF-8 bytes — computed once
    /// at validation so evaluation and fingerprinting cannot fold
    /// differently.
    let foldedTask: [UInt8]?
    public let workspace: Workspace
    /// An exact worker tag. One tag filter groups a caller's current question;
    /// callers needing another group make another bounded listing.
    public let tag: String?
    /// The lineage root a `scope=session` listing narrows to — cowork's own
    /// derived value for the session this process belongs to, never a caller's
    /// word. `nil` is `scope=global`, which restricts nothing.
    ///
    /// It carries a root rather than the caller's word so that two coworks
    /// under one host session ask the same question and share one cursor
    /// fingerprint, while a replacement that minted its own root asks a
    /// different one and is told so.
    public let sessionRoot: String?

    /// Whether this filter restricts anything at all. When it does not, the
    /// listing is the shipped unfiltered traversal, byte for byte — no
    /// progress line, no membership vocabulary, nothing for an existing
    /// consumer to trip on. `scope=global` is exactly that case, which is why
    /// `global` answers what `list` has always answered.
    public var narrows: Bool {
        id != nil || state != nil || backend != nil || task != nil || workspace != .any || tag != nil
            || sessionRoot != nil
    }

    /// The one way in: every bound and vocabulary is checked here, before
    /// the value exists to be evaluated or fingerprinted.
    public init(id: String? = nil, state: String? = nil, backend: String? = nil,
                task: String? = nil, workspace: Workspace = .any, tag: String? = nil,
                sessionRoot: String? = nil) throws {
        if let id {
            guard id.utf8.count <= Bound.idBytes else {
                throw Refusal.oversized(.id, bytes: id.utf8.count, limit: Bound.idBytes)
            }
            guard Listing.isDispatchIdentifier(id) else {
                throw Refusal.identifierMalformed(id)
            }
        }
        if let state {
            guard state.utf8.count <= Bound.stateBytes else {
                throw Refusal.oversized(.state, bytes: state.utf8.count,
                                        limit: Bound.stateBytes)
            }
            // The closed vocabulary is the enum's own spellings, matched
            // exactly: case variants and stray whitespace are refusals, not
            // near-misses, because each would silently be an empty answer.
            guard DispatchState.allCases.contains(where: { $0.rawValue == state }) else {
                throw Refusal.stateOutsideVocabulary(state)
            }
        }
        if let backend {
            guard backend.utf8.count <= Bound.backendBytes else {
                throw Refusal.oversized(.backend, bytes: backend.utf8.count,
                                        limit: Bound.backendBytes)
            }
            guard !backend.isEmpty else { throw Refusal.backendEmpty }
        }
        if case let .exact(path) = workspace {
            guard path.utf8.count <= Bound.workspacePathBytes else {
                throw Refusal.oversized(.workspace, bytes: path.utf8.count,
                                        limit: Bound.workspacePathBytes)
            }
        }
        if let task {
            guard task.utf8.count <= Bound.taskBytes else {
                throw Refusal.oversized(.task, bytes: task.utf8.count,
                                        limit: Bound.taskBytes)
            }
            guard !task.isEmpty else { throw Refusal.taskEmpty }
            let folded = Self.canonicalCaseless(task)
            guard !folded.isEmpty else { throw Refusal.taskFoldsToNothing }
            guard folded.count <= Bound.foldedTaskBytes else {
                throw Refusal.taskOversizedAfterFolding(bytes: folded.count,
                                                        limit: Bound.foldedTaskBytes)
            }
            foldedTask = folded
        } else {
            foldedTask = nil
        }
        if let tag {
            guard tag.utf8.count <= Bound.tagBytes else {
                throw Refusal.oversized(.tag, bytes: tag.utf8.count, limit: Bound.tagBytes)
            }
            guard !tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw Refusal.tagBlank
            }
        }
        self.id = id
        self.state = state
        self.backend = backend
        self.task = task
        self.workspace = workspace
        self.tag = tag
        self.sessionRoot = sessionRoot
    }

    // MARK: Evaluation

    /// The pre-decode short circuit: an identifier predicate is decided from
    /// the validated directory name, before a candidate's record is read at
    /// all. Known false dominates unknown, so a damaged record with a
    /// definitely mismatching id is excluded without decoding — never
    /// surfaced as an unknown that would claim uncertainty where there is
    /// none.
    func excludesByIdentifier(_ candidate: String) -> Bool {
        guard let id else { return false }
        return !Self.exactBytes(id, candidate)
    }

    /// Membership of a record cowork read whole. The six caller-valued
    /// predicates are all decidable from a whole record — a `nil` workspace IS
    /// the established fact that no directory action was applied.
    ///
    /// `scope` is the exception, and it is the only one: a record written
    /// before lineage existed carries no root at all, so a whole, undamaged
    /// record can still have no answer to which session it belongs to.
    /// Dropping it would state it is somebody else's work and returning it
    /// plainly would state it is yours — both are claims cowork never
    /// established (ADR 001 clause 7), so it comes back tagged.
    func membership(of record: DispatchRecord) -> Membership {
        if let id, !Self.exactBytes(id, record.id.value) { return .excluded }
        if let state, state != record.state.rawValue { return .excluded }
        if let backend, !Self.exactBytes(backend, record.backend) { return .excluded }
        if let foldedTask,
           !Self.contains(haystack: Self.canonicalCaseless(record.task), needle: foldedTask) {
            return .excluded
        }
        switch workspace {
        case .any:
            break
        case .none:
            if record.workspace != nil { return .excluded }
        case let .exact(path):
            guard let recorded = record.workspace?.path,
                  Self.exactBytes(path, recorded) else { return .excluded }
        }
        if let tag,
           !record.tags.contains(where: { Self.exactBytes(tag, $0) }) {
            return .excluded
        }
        if let sessionRoot {
            guard let recorded = record.lineage?.root else { return .unknown([.scope]) }
            if !Self.exactBytes(sessionRoot, recorded) { return .excluded }
        }
        return .confirmed
    }

    /// Membership of a candidate whose record could not be read. The id came
    /// from the directory name and is ALWAYS decidable — a tested evaluator
    /// invariant, not a promise in prose — so an id-only question has a
    /// definite answer even here. Every other requested predicate is
    /// unknown: discarding the row could hide the very dispatch somebody is
    /// recovering, and returning it as an ordinary match would claim
    /// something cowork never established.
    func membership(ofDamagedCandidate candidate: String) -> Membership {
        if let id, !Self.exactBytes(id, candidate) { return .excluded }
        var unanswered: [Field] = []
        if state != nil { unanswered.append(.state) }
        if backend != nil { unanswered.append(.backend) }
        if task != nil { unanswered.append(.task) }
        if workspace != .any { unanswered.append(.workspace) }
        if tag != nil { unanswered.append(.tag) }
        if sessionRoot != nil { unanswered.append(.scope) }
        return unanswered.isEmpty ? .confirmed : .unknown(unanswered)
    }

    // MARK: The canonical caseless profile

    /// The pinned transform: canonical decomposition, full Unicode case
    /// folding from the generated `CaseFolding` table, canonical
    /// decomposition again — the standard canonical caseless form, computed
    /// from frozen data and never from the process locale. Returned as UTF-8
    /// bytes because two canonical-caseless texts match exactly when their
    /// decomposed bytes do; `String ==` would re-normalise and blur the very
    /// distinction the exact fields preserve.
    static func canonicalCaseless(_ text: String) -> [UInt8] {
        let decomposed = text.decomposedStringWithCanonicalMapping
        var folded = String.UnicodeScalarView()
        for scalar in decomposed.unicodeScalars {
            if let mapping = CaseFolding.folded(scalar) {
                folded.append(contentsOf: mapping.unicodeScalars)
            } else {
                folded.append(scalar)
            }
        }
        return Array(String(folded).decomposedStringWithCanonicalMapping.utf8)
    }

    /// Substring search over canonical bytes, Boyer–Moore–Horspool so a long
    /// task is walked once with skips rather than byte by byte per position.
    static func contains(haystack: [UInt8], needle: [UInt8]) -> Bool {
        guard !needle.isEmpty else { return true }
        guard needle.count <= haystack.count else { return false }
        var skip = [Int](repeating: needle.count, count: 256)
        for (offset, byte) in needle.enumerated().dropLast() {
            skip[Int(byte)] = needle.count - 1 - offset
        }
        var end = needle.count - 1
        while end < haystack.count {
            var back = needle.count - 1
            var position = end
            while haystack[position] == needle[back] {
                if back == 0 { return true }
                back -= 1
                position -= 1
            }
            end += skip[Int(haystack[end])]
        }
        return false
    }

    /// Exact means the values' UTF-8 bytes. Swift's `==` is canonical
    /// equivalence, which would quietly normalise a caller's bytes — and let
    /// two genuinely different byte sequences share a cursor fingerprint.
    static func exactBytes(_ a: String, _ b: String) -> Bool {
        a.utf8.elementsEqual(b.utf8)
    }

    // MARK: The fingerprint

    /// The canonical filter fingerprint the cursor carries: a stable digest
    /// over a typed, length-delimited encoding — never the filter's own
    /// text, because a token lands in every log a caller keeps and a
    /// fingerprint that can be read back is a disclosure channel.
    ///
    /// The encoding carries a field tag, an operator tag, and the
    /// absent/null/value distinction for every declared field, each value
    /// length-delimited — a fixed field order alone cannot tell an absent
    /// field from an empty one, or one value's end from the next's start.
    /// Only the TASK contributes its transformed bytes; every exact field
    /// contributes the exact bytes its comparator uses, so `backend: Claude`
    /// and `backend: claude` fingerprint apart while two caseless-equivalent
    /// task needles fingerprint together. The matching profile version is
    /// inside, so a profile change refuses old cursors by construction.
    var fingerprint: String {
        var canonical = [UInt8]()
        // v2: the encoding gained the `scope` field. The version word moves
        // with the encoding so a continuation minted before it is refused by
        // construction rather than by a digest that happens to differ.
        canonical.append(contentsOf: Array("cw-list-filter-v3\n".utf8))
        canonical.append(contentsOf: Array("profile=\(Self.matchingProfile)\n".utf8))
        appendField(.id, comparator: "exact", value: id.map { Array($0.utf8) }, into: &canonical)
        appendField(.state, comparator: "exact-closed", value: state.map { Array($0.utf8) },
                    into: &canonical)
        appendField(.backend, comparator: "exact-open", value: backend.map { Array($0.utf8) },
                    into: &canonical)
        appendField(.task, comparator: "canonical-caseless-contains", value: foldedTask,
                    into: &canonical)
        switch workspace {
        case .any:
            appendField(.workspace, comparator: "exact-nullable", value: nil, into: &canonical)
        case .none:
            appendNull(.workspace, comparator: "exact-nullable", into: &canonical)
        case let .exact(path):
            appendField(.workspace, comparator: "exact-nullable", value: Array(path.utf8),
                        into: &canonical)
        }
        appendField(.tag, comparator: "exact-membership", value: tag.map { Array($0.utf8) },
                    into: &canonical)
        // The ROOT and not the caller's word, so `session` under two different
        // host sessions fingerprints apart: resuming one session's position
        // under another's question would skip earlier matches silently, which
        // is the defect the fingerprint exists to catch.
        appendField(.scope, comparator: "exact", value: sessionRoot.map { Array($0.utf8) },
                    into: &canonical)
        let digest = SHA256.hash(data: Data(canonical))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// `field|operator|A` for absent, `field|operator|V<count>:<bytes>` for a
    /// value — the count in canonical decimal, so no byte a value contains
    /// can masquerade as structure.
    private func appendField(_ field: Field, comparator name: String, value: [UInt8]?,
                             into canonical: inout [UInt8]) {
        canonical.append(contentsOf: Array("\(field.rawValue)|\(name)|".utf8))
        if let value {
            canonical.append(contentsOf: Array("V\(value.count):".utf8))
            canonical.append(contentsOf: value)
        } else {
            canonical.append(contentsOf: Array("A".utf8))
        }
        canonical.append(contentsOf: Array("\n".utf8))
    }

    /// `field|operator|N`: explicitly null, which is a VALUE — distinct from
    /// absent and from any path, including the empty one.
    private func appendNull(_ field: Field, comparator name: String,
                            into canonical: inout [UInt8]) {
        canonical.append(contentsOf: Array("\(field.rawValue)|\(name)|N\n".utf8))
    }
}
