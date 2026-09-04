import CryptoKit
import Darwin
import Foundation

/// Everything cowork can establish about continuing a finished dispatch — and,
/// just as deliberately, the line it will not cross.
///
/// **Cowork does not think.** It checks mechanically, surfaces differences and
/// hands the decision back to the calling agent, which asks the person. Nothing
/// in this file decides that a difference is harmless, and nothing in it fills
/// absent evidence in with success.
///
/// The shape, end to end:
///
/// ```
///   at admission   attempt-of=<predecessor>, carrying NO claim, and the
///                  fingerprint of what is about to run
///   before launch  everything the fingerprint can settle, or a refusal that
///                  carries the diff
///   after the run  the handle that came back == the handle cowork sent?
///                    yes → continued, unless the chain forfeited it
///                    no  → unwitnessed, and the handle that DID come back
///                          recorded beside the verdict
/// ```

// MARK: The handle

public enum ContinuationHandle {

    /// The handle a run left behind: what the capture SAW, and — for a record
    /// sealed before anything looked — what survived in its transcript.
    ///
    /// **The one door, and it is record-first.** The stored handle was read off
    /// stdout as the bytes went past, before any bound applied. The transcript
    /// is a two-thousand byte tail of a one-mebibyte window of the same stream.
    /// Where both answer they are answering about one run and the complete
    /// observation is the one to believe; where only the transcript answers it
    /// still does, because every record on every disk from before the capture
    /// existed has nothing else to offer — and six servers on older builds are
    /// reading those bytes right now.
    ///
    /// The transcript arm keeps the LAST object that carries the field, because
    /// a backend printing a stream ends with the one describing the finished run
    /// — reading the first would let an early progress frame decide what a later
    /// summary corrected. `ContinuationScanner` keeps the same rule on the way
    /// in, so the two arms cannot disagree about which object won.
    ///
    /// `nil` is a real answer and the honest one. A run that produced no
    /// completion object issued nothing, and a guess is not a handle: that is
    /// the whole reason a failed resume cannot be misread as a successful one.
    public static func read(_ field: String, stored: String?,
                            from output: RetainedOutput?) -> String? {
        // An empty stored handle is a store that wrote no handle. Sending one
        // would put an empty operand behind the resume flag and turn a MISSING
        // continuation into a failed one, which is a different thing to tell a
        // caller.
        if let stored, !stored.isEmpty { return stored }
        guard let text = output?.standardOutput.text else { return nil }
        var found: String?
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)),
                  let table = object as? [String: Any],
                  let handle = table[field] as? String, !handle.isEmpty else { continue }
            found = handle
        }
        return found
    }
}

// MARK: Reading the handle off the bytes as they go past

/// The configured continuation field, taken off a worker's stdout AS IT
/// STREAMS — in front of every bound cowork keeps.
///
/// **The measurement that put this here.** A handle used to be read only from
/// the retained transcript, which is the last two thousand bytes of the last
/// mebibyte of a stream. A backend that prints its handle ONCE, on the first
/// line, therefore lost it on every run long enough to matter: measured
/// 2026-09-02, not one of 187 codex-family dispatch records on the user's disk
/// had ever captured a handle, and one run that streamed 4.8 MB retained 1,992
/// bytes of the wrong end. The row had said `continuation_field = "thread_id"`
/// the whole time; nothing consulted it until the run was over.
///
/// **Generic by construction.** The field is whatever the row named. Any
/// complete newline-terminated line that parses as a JSON object with a
/// non-empty STRING at that key is a candidate, and the LAST candidate wins —
/// the rule `ContinuationHandle.read` already documents. There is no frame-type
/// test and no product name here, because cowork knows formats and never
/// products: a build that recognised one agent's completion frame would be a
/// build that silently reads nothing for the next agent.
///
/// Owned by one `CaptureRing` and touched only under that ring's lock, exactly
/// as `CredentialRedactor` is. It does no allocation per byte and no parsing at
/// all for a line that does not mention the field: slow work here holds the
/// lock the descriptor's read handler needs, which fills the kernel pipe and
/// changes the worker being observed.
final class ContinuationScanner {
    /// What a line may reach before cowork stops buffering it, in bytes.
    ///
    /// A worker that never writes a newline must not be able to make cowork
    /// hold its whole output in memory in FRONT of the bound that exists to
    /// stop exactly that. Sixty-four kibibytes is far past any completion
    /// object a real agent prints and far below anything that matters to a
    /// supervisor holding a hundred dispatches.
    static let lineBound = 64 * 1024

    private let field: String
    /// `"<field>"` as bytes: the cheap test a line has to pass before anything
    /// is parsed. A key whose name were spelled with JSON escapes rather than
    /// literally would slip past it — that is a handle MISSED, never a wrong one
    /// recorded, and nothing emits a key that way.
    private let quotedField: [UInt8]
    /// The line being assembled, because a pipe delivers what it delivers and a
    /// JSON object can arrive in three reads.
    private var pending: [UInt8] = []
    /// True while a line past the bound is being thrown away. Scanning resumes
    /// at the next newline: abandoning one line may not cost the ones after it.
    private var abandoning = false
    private var found: String?

    /// `nil` field is not expressible: a channel nobody reads a handle from
    /// gets no scanner at all, so stderr and every row with no continuation
    /// mechanism pay nothing.
    init(field: String) {
        self.field = field
        quotedField = Array("\"\(field)\"".utf8)
    }

    /// The handle established so far, from complete lines only.
    ///
    /// An unterminated line is not evidence yet: nothing can tell a line the
    /// worker has finished from one it is halfway through until either a
    /// newline or the end of the stream arrives.
    var handle: String? { found }

    /// Produced bytes, in the order the ring will store them.
    ///
    /// **By the line and never by the byte**, and that is a measured
    /// requirement rather than a preference. This runs under the ring's lock,
    /// which is the lock the descriptor's read handler needs: work here does
    /// not merely cost time, it stops the pipe draining and changes the worker
    /// being observed. A per-byte loop over a megabyte of output with no
    /// newline in it — `dd if=/dev/zero`, a worker printing a binary — held
    /// that lock long enough that the live mirror's own byte account stopped
    /// keeping up, and two mirror journeys that pass on main failed on this
    /// branch while passing alone. Freeing the buffer's capacity at every
    /// bound made it worse, regrowing it from nothing sixteen times per
    /// megabyte.
    ///
    /// `firstIndex(of:)` over a `Data` slice is a vectorised search, so the
    /// newline-free case now costs one scan of the chunk and no copying at all.
    func consume(_ bytes: Data) {
        guard !field.isEmpty else { return }
        var rest = bytes[...]
        while let newline = rest.firstIndex(of: UInt8(ascii: "\n")) {
            if !abandoning {
                let line = rest[rest.startIndex..<newline]
                if pending.isEmpty {
                    // The ordinary case — a whole line arrived in one read, so
                    // it never has to be copied into the buffer to be judged.
                    judge(line)
                } else {
                    pending.append(contentsOf: line)
                    judge(pending[...])
                }
            }
            pending.removeAll(keepingCapacity: true)
            abandoning = false
            rest = rest[rest.index(after: newline)...]
        }
        guard !abandoning else { return }
        // What is left has no newline in it, so it belongs to the line still
        // being assembled.
        if pending.count + rest.count > Self.lineBound {
            // Dropped WHOLE rather than truncated. A prefix of a JSON object is
            // not an object, and answering out of one would be cowork reading
            // evidence it had already decided to discard. The capacity is KEPT:
            // the next line will want it, and giving it back here is what made
            // a newline-free megabyte expensive.
            pending.removeAll(keepingCapacity: true)
            abandoning = true
            return
        }
        pending.append(contentsOf: rest)
    }

    /// Nothing more is coming: settle the final line and answer.
    ///
    /// The last line of a stream legitimately arrives without its newline — the
    /// worker exited after writing it — and by here no further byte can
    /// complete it. This is the same reading `ContinuationHandle.read`'s
    /// transcript arm has always taken of a trailing fragment, and the two
    /// doors have to agree: a truncated object does not parse, so nothing is
    /// invented either way.
    ///
    /// Idempotent. The ring flushes at its freeze and the value is read off the
    /// snapshot afterwards, so an answer that moved between those two would be a
    /// handle whose presence depended on who asked first.
    @discardableResult
    func finish() -> String? {
        if !abandoning, !pending.isEmpty { judge(pending) }
        pending.removeAll(keepingCapacity: false)
        abandoning = false
        return found
    }

    /// One complete line, if it is a candidate at all.
    ///
    /// Takes any byte slice, so the common path — a whole line delivered in one
    /// read — is judged where it already sits rather than copied into `pending`
    /// first.
    private func judge<Bytes: RandomAccessCollection>(_ whole: Bytes)
        where Bytes.Element == UInt8, Bytes.Index == Int {
        // CRLF: the carriage return goes before the parser sees it, exactly as
        // the stream-json extractor drops it.
        var line = whole[...]
        if line.last == UInt8(ascii: "\r") { line = line.dropLast() }
        guard line.count >= quotedField.count, contains(quotedField, in: line) else { return }
        guard let object = try? JSONSerialization.jsonObject(with: Data(line)),
              let table = object as? [String: Any],
              let handle = table[field] as? String, !handle.isEmpty else { return }
        // LAST wins, and a later line that names the field badly leaves the
        // good one standing: it is not a candidate, so it does not replace one.
        found = handle
    }

    /// A plain byte search. `Data.range(of:)` would allocate a `Data` per line;
    /// this walks the bytes already in hand.
    private func contains<Bytes: RandomAccessCollection>(_ needle: [UInt8], in haystack: Bytes)
        -> Bool where Bytes.Element == UInt8, Bytes.Index == Int {
        guard !needle.isEmpty, haystack.count >= needle.count else { return false }
        let last = haystack.endIndex - needle.count
        var start = haystack.startIndex
        while start <= last {
            if haystack[start] == needle[0] {
                var offset = 1
                while offset < needle.count, haystack[start + offset] == needle[offset] {
                    offset += 1
                }
                if offset == needle.count { return true }
            }
            start += 1
        }
        return false
    }
}

// MARK: What a run may claim about having continued

/// The verdict, and the only field that may ever say `continued`.
///
/// Three values and no fourth. `unwitnessed` is what a caller branches on when
/// the comparison itself failed — a different handle, or none at all — and the
/// forfeited spelling is what a caller branches on when the comparison held and
/// was not cowork's to believe.
public enum ContinuationVerdict: String, Equatable, Sendable {
    case continued
    case unwitnessed
    case forfeited = "unwitnessed_after_acknowledged_backend_change"
}

/// Whether a handle issued by this dispatch may ever be witnessed at all.
///
/// It has ONE cause. Round 5 argued for positive provenance — a registry of
/// issuers proven to echo a handle back — and that was cut when nothing in the
/// product would ever add to such a registry, leaving `continued` unreachable
/// and the code computing it dead. What proves an issuer now is an acceptance
/// row against the real agent, checked every build like every other row.
///
/// So `unproven` means exactly one thing: this handle's chain crossed an
/// acknowledged backend change, and every descendant inherits that for ever.
public enum ContinuationWitness: String, Equatable, Sendable, Codable {
    case proven
    case unproven
}

// MARK: The transition an acknowledgement names

/// The change a caller looked at, asked their user about, and came back naming.
///
/// All three parts, because naming fewer approves something else. A boolean
/// establishes only that somebody sent `true`; naming only the destination
/// still names it after the world has moved again, and can be replayed against
/// a different predecessor issued under a third shape.
public struct ContinuationTransition: Equatable, Sendable, Codable {
    public let predecessor: String
    public let predecessorFingerprint: String
    public let currentFingerprint: String

    public init(predecessor: String, predecessorFingerprint: String, currentFingerprint: String) {
        self.predecessor = predecessor
        self.predecessorFingerprint = predecessorFingerprint
        self.currentFingerprint = currentFingerprint
    }
}

// MARK: What a dispatch froze about continuing, and about continuing FROM

/// The continuation facts a record carries from its birth.
///
/// Frozen at admission for the reason the session driver is: what issued a
/// handle has to be readable by a later process holding nothing but the file,
/// and a configuration reload must not be able to change what a settled
/// dispatch says it ran under.
///
/// Nothing here is written twice. The handle this dispatch ISSUED and the
/// verdict about the one it was GIVEN are both derived from the transcript that
/// was already settled, so a follow-up never reopens a record and a settled
/// record is never rewritten (ADR 018).
public struct ContinuationEvidence: Equatable, Sendable, Codable {
    /// What issued the handle: the whole effective invocation, measured from
    /// the same immutable snapshot the launch was built from.
    public let fingerprint: ContinuationFingerprint
    /// The predecessor this dispatch was built from, for a follow-up. `nil` for
    /// a dispatch that began a chain rather than continuing one.
    public let attempt: Attempt?
    /// Whether a handle issued HERE may ever be witnessed.
    public let witness: ContinuationWitness

    public init(fingerprint: ContinuationFingerprint, attempt: Attempt? = nil,
                witness: ContinuationWitness = .proven) {
        self.fingerprint = fingerprint
        self.attempt = attempt
        self.witness = witness
    }

    /// The lineage pointer and everything cowork sent on its strength.
    ///
    /// It is written the moment a follow-up is ADMITTED, long before anything is
    /// witnessed — which is why the pointer is spelt `attempt-of` and why no
    /// projection may derive continuation from it.
    public struct Attempt: Equatable, Sendable, Codable {
        public let predecessor: String
        public let handleSent: String
        /// The transition a caller acknowledged to buy this launch, if it
        /// needed one. Recorded whole, so a later reader sees WHICH change was
        /// approved rather than merely that something was.
        public let acknowledged: ContinuationTransition?

        public init(predecessor: String, handleSent: String,
                    acknowledged: ContinuationTransition? = nil) {
            self.predecessor = predecessor
            self.handleSent = handleSent
            self.acknowledged = acknowledged
        }
    }

    /// Where this dispatch's own handle is read from in what its worker said.
    public var field: String { fingerprint.continuationField }

    /// What this dispatch established about the conversation it attempted to
    /// continue, given the handle that actually came back.
    ///
    /// The order of the two tests is the design's and not a convenience. The
    /// comparison is asked FIRST, so "a different handle came back" and "no
    /// handle came back" stay the plain `unwitnessed` they are — the forfeited
    /// word is for the case where the equality held and was not cowork's to
    /// believe, and using it for a failed comparison would tell a caller the
    /// wrong thing about why.
    public func verdict(handleReturned: String?) -> ContinuationVerdict? {
        guard let attempt else { return nil }
        guard let handleReturned, handleReturned == attempt.handleSent else { return .unwitnessed }
        return witness == .proven ? .continued : .forfeited
    }
}

// MARK: The fingerprint — what issued the handle

/// The identity of the thing that issued a continuation handle.
///
/// A handle is an opaque string and means nothing without its issuer, so cowork
/// records that issuer's identity with the dispatch and compares it EXACTLY at
/// follow-up (ADR 003 clause 6). No "close enough", no precedence, and no field
/// cowork decides is cosmetic: a Homebrew upgrade that moves the executable and
/// a credential swap that means a different account are indistinguishable to
/// cowork, and it says so rather than choosing.
///
/// Every stable input that decides what the process IS is in here, which took
/// three adversarial rounds to get right:
///
/// ```
///   executable identity     the resolved path AND a digest of its CONTENT —
///                           device, inode, size and mtime can all be restored
///                           after a rewrite, and mtime is settable by anyone
///   continuation contract   BOTH keys: `resume_args`, how the handle goes
///                           back, and `continuation_field`, where it was read
///   effective invocation    base `args`, `task_delivery`, the configured
///                           `env`, `workspace_args` — a row can keep
///                           everything above identical and turn MODE=resume
///                           into MODE=echo
/// ```
///
/// The configured `env` enters as COMMITMENTS and never as values. ADR 003
/// clause 6 keeps resolved secret bytes out of the fingerprint and ADR 006
/// clause 4 keeps them out of diagnostics — but comparing only the NAME misses
/// the change the design itself calls material, so equality is decidable and
/// the bytes are not recoverable from anything that was written down.
public struct ContinuationFingerprint: Equatable, Sendable, Codable {
    public let backend: String
    /// The absolute pathname the row was frozen to.
    public let executable: String
    /// A digest of the bytes behind that pathname. See `ExecutableImage.digest`
    /// for exactly what this establishes and what it does not.
    public let executableDigest: String
    public let arguments: [String]
    public let taskDelivery: String
    public let workspaceArguments: [String]
    public let resumeArguments: [String]
    /// How the model rides, for a row that takes one at dispatch time.
    ///
    /// It is here for the reason round four of the follow_up design gave for
    /// base `args` and `env`, and it was missed only because `model_args` did
    /// not exist when that round ran: a row can keep its executable, its
    /// credential, its `resume_args` and its `continuation_field` identical and
    /// move the model from `["-m", "opencode/{model}"]` to `["--model",
    /// "{model}"]`, and the SAME recorded model then reaches the worker as a
    /// different command. Command shape is evidentiary, so command shape is
    /// fingerprinted — all of it.
    public let modelArguments: [String]
    /// Which providers the row fronts, for a row whose credential is chosen by
    /// the dispatch rather than declared.
    ///
    /// Here for the reason `modelArguments` is, one step further along: a row
    /// can keep its executable, its argv, its `resume_args` and its
    /// `continuation_field` identical, stop fronting the provider whose key its
    /// predecessor's worker was handed, and the same recorded model then runs
    /// under a DIFFERENT SECRET — or is refused outright. Which credential
    /// authority a run has is evidentiary, so it is fingerprinted.
    ///
    /// Empty for every row that fronts none, which is every row that existed
    /// before this key: the encoding is length-delimited, so an empty list adds
    /// a component without changing what any other one means.
    public let frontedProviders: [String]
    public let continuationField: String
    /// Configured environment entry name → keyed commitment to its value. The
    /// values themselves reach neither this record nor any diagnostic.
    public let environmentCommitments: [String: String]

    public init(backend: String, executable: String, executableDigest: String,
                arguments: [String], taskDelivery: String, workspaceArguments: [String],
                resumeArguments: [String], modelArguments: [String],
                frontedProviders: [String] = [], continuationField: String,
                environmentCommitments: [String: String]) {
        self.backend = backend
        self.executable = executable
        self.executableDigest = executableDigest
        self.arguments = arguments
        self.taskDelivery = taskDelivery
        self.workspaceArguments = workspaceArguments
        self.resumeArguments = resumeArguments
        self.modelArguments = modelArguments
        self.frontedProviders = frontedProviders
        self.continuationField = continuationField
        self.environmentCommitments = environmentCommitments
    }

    /// Old bytes read as "fronts nothing". `frontedProviders` joined the
    /// fingerprint on 2026-09-04, and a record sealed before then carries no
    /// such key; a synthesized decoder would refuse the whole record over it,
    /// making every handle written before today unreadable. Absence is history,
    /// never damage — the rule every other late-arriving field here keeps.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        backend = try c.decode(String.self, forKey: .backend)
        executable = try c.decode(String.self, forKey: .executable)
        executableDigest = try c.decode(String.self, forKey: .executableDigest)
        arguments = try c.decode([String].self, forKey: .arguments)
        taskDelivery = try c.decode(String.self, forKey: .taskDelivery)
        workspaceArguments = try c.decode([String].self, forKey: .workspaceArguments)
        resumeArguments = try c.decode([String].self, forKey: .resumeArguments)
        modelArguments = try c.decode([String].self, forKey: .modelArguments)
        frontedProviders = try c.decodeIfPresent([String].self, forKey: .frontedProviders) ?? []
        continuationField = try c.decode(String.self, forKey: .continuationField)
        environmentCommitments = try c.decode([String: String].self, forKey: .environmentCommitments)
    }

    /// The one string an acknowledgement names this issuer by.
    ///
    /// A digest over a typed, length-delimited encoding rather than the
    /// components' own text: a fingerprint travels into a caller's logs, and one
    /// that could be read back would be a disclosure channel for a commitment
    /// that exists precisely so nothing is disclosed.
    public var value: String {
        var canonical = [UInt8]()
        canonical += Array("cw-continuation-fingerprint-v1\n".utf8)
        append("backend", Array(backend.utf8), into: &canonical)
        append("executable", Array(executable.utf8), into: &canonical)
        append("executable-digest", Array(executableDigest.utf8), into: &canonical)
        appendList("args", arguments, into: &canonical)
        append("task_delivery", Array(taskDelivery.utf8), into: &canonical)
        appendList("workspace_args", workspaceArguments, into: &canonical)
        appendList("resume_args", resumeArguments, into: &canonical)
        appendList("model_args", modelArguments, into: &canonical)
        appendList("providers", frontedProviders, into: &canonical)
        append("continuation_field", Array(continuationField.utf8), into: &canonical)
        for name in environmentCommitments.keys.sorted() {
            append("env.\(name)", Array(environmentCommitments[name]!.utf8), into: &canonical)
        }
        let digest = SHA256.hash(data: Data(canonical))
        return "cw-fp-" + digest.map { String(format: "%02x", $0) }.joined()
    }

    /// `name|V<count>:<bytes>`, the count in canonical decimal, so no byte a
    /// value carries can masquerade as structure and no two different component
    /// sets can encode the same way.
    private func append(_ name: String, _ value: [UInt8], into canonical: inout [UInt8]) {
        canonical += Array("\(name)|V\(value.count):".utf8)
        canonical += value
        canonical.append(0x0A)
    }

    /// A list, with its own length in front of the elements — otherwise
    /// `["a", "bc"]` and `["ab", "c"]` would encode alike.
    private func appendList(_ name: String, _ values: [String], into canonical: inout [UInt8]) {
        canonical += Array("\(name)|L\(values.count)\n".utf8)
        for (index, value) in values.enumerated() {
            append("\(name).\(index)", Array(value.utf8), into: &canonical)
        }
    }

    /// The fingerprint to FREEZE with a new dispatch, or `nil` for a row that
    /// declares no continuation mechanism at all.
    ///
    /// `nil` rather than an empty fingerprint, because a row with no contract
    /// issues no handle: there would be nothing for the identity to be the
    /// identity OF, and freezing one would cost every ordinary dispatch a read
    /// of its own executable for a measurement nobody will ever compare.
    static func of(_ name: String, _ descriptor: Descriptor,
                   committing commitment: ContinuationCommitment) -> ContinuationFingerprint? {
        guard descriptor.carriesContinuation else { return nil }
        return measuring(name, descriptor, committing: commitment)
    }

    /// The fingerprint of this row as it stands, whatever it declares.
    ///
    /// Unconditional, because `follow_up` has to be able to compare against a
    /// row that has since DROPPED the contract — that is one of the changes the
    /// diff exists to surface, and answering "no fingerprint" for it would turn
    /// a backend change into a missing handle.
    static func measuring(_ name: String, _ descriptor: Descriptor,
                          committing commitment: ContinuationCommitment)
        -> ContinuationFingerprint {
        var commitments: [String: String] = [:]
        for (key, value) in descriptor.environment {
            commitments[key] = commitment.to(value, named: key)
        }
        return ContinuationFingerprint(
            backend: name,
            executable: descriptor.executable,
            executableDigest: ExecutableImage.digest(of: descriptor.executable),
            arguments: descriptor.arguments,
            taskDelivery: descriptor.taskDelivery.rawValue,
            workspaceArguments: descriptor.workspaceArguments,
            resumeArguments: descriptor.resumeArguments,
            modelArguments: descriptor.modelArguments,
            frontedProviders: descriptor.frontedProviders,
            // The empty spelling is the row declaring none, and it is a value
            // like any other here: a row that stopped naming a field is a row
            // that reads its handle from somewhere else now.
            continuationField: descriptor.continuationField ?? "",
            environmentCommitments: commitments)
    }

    // MARK: The diff a refusal carries

    /// One field that moved, and both ends of it where both ends may be shown.
    ///
    /// A refusal that said only "something changed" would send the caller
    /// looking for it themselves, which is the opposite of a question they can
    /// put to their user.
    public struct Difference: Equatable, Sendable {
        public let field: String
        public let detail: String

        var rendered: String { "  \(field)  \(detail)" }
    }

    /// Every field of this issuer that is not the same in `other`, in a fixed
    /// order so two refusals about one change read the same way twice.
    public func differences(to other: ContinuationFingerprint) -> [Difference] {
        var moved: [Difference] = []
        if backend != other.backend {
            moved.append(Difference(field: "backend", detail: "\(backend) → \(other.backend)"))
        }
        if executable != other.executable {
            moved.append(Difference(field: "executable",
                                    detail: "\(executable) → \(other.executable)"))
        } else if executableDigest != other.executableDigest {
            // Nothing MOVED: the path is the same path and the row is
            // untouched, and only the bytes behind it changed — which is exactly
            // what an in-place upgrade does. Content is the only thing that
            // answers "the same executable".
            moved.append(Difference(
                field: "executable",
                detail: "\(executable) (the same path, different bytes: "
                    + "\(executableDigest) → \(other.executableDigest))"))
        }
        if arguments != other.arguments {
            moved.append(Difference(field: "args",
                                    detail: "\(Self.listed(arguments)) → "
                                        + Self.listed(other.arguments)))
        }
        if taskDelivery != other.taskDelivery {
            moved.append(Difference(field: "task_delivery",
                                    detail: "\(taskDelivery) → \(other.taskDelivery)"))
        }
        if workspaceArguments != other.workspaceArguments {
            moved.append(Difference(field: "workspace_args",
                                    detail: "\(Self.listed(workspaceArguments)) → "
                                        + Self.listed(other.workspaceArguments)))
        }
        if resumeArguments != other.resumeArguments {
            moved.append(Difference(field: "resume_args",
                                    detail: "\(Self.listed(resumeArguments)) → "
                                        + Self.listed(other.resumeArguments)))
        }
        if modelArguments != other.modelArguments {
            moved.append(Difference(field: "model_args",
                                    detail: "\(Self.listed(modelArguments)) → "
                                        + Self.listed(other.modelArguments)))
        }
        if continuationField != other.continuationField {
            moved.append(Difference(field: "continuation_field",
                                    detail: "\(continuationField) → \(other.continuationField)"))
        }
        // NAMES ONLY, in every direction. The caller still learns WHICH entry
        // moved, because that is the question they have to put to their user —
        // the name is not the secret, and the value is one diagnostics may
        // never carry (ADR 006 clause 4).
        let was = Set(environmentCommitments.keys), now = Set(other.environmentCommitments.keys)
        let gone = was.subtracting(now)
        let arrived = now.subtracting(was)
        let rotated = was.intersection(now)
            .filter { environmentCommitments[$0] != other.environmentCommitments[$0] }
        for (label, names) in [("entries no longer set", gone), ("entries now set", arrived),
                               ("entries whose value moved", rotated)] where !names.isEmpty {
            moved.append(Difference(field: "env",
                                    detail: "\(label): \(names.sorted().joined(separator: ", "))"))
        }
        return moved
    }

    private static func listed(_ values: [String]) -> String {
        "[" + values.map { "\"\($0)\"" }.joined(separator: ", ") + "]"
    }
}

// MARK: The image behind the pathname

enum ExecutableImage {

    /// What is said about an image cowork could not open at all.
    ///
    /// It is deliberately one word rather than an errno: two unopenable images
    /// then compare equal, which is the conservative answer for the only way
    /// this is reached — a row whose executable has been removed since it ran,
    /// where the follow-up is about to fail its spawn anyway and would learn
    /// nothing from a fingerprint difference it cannot act on.
    static let unreadable = "unreadable"

    /// A digest of the image's CONTENT, taken through ONE descriptor opened
    /// here.
    ///
    /// **What this establishes, and what it does not.** Opening once and
    /// digesting through that descriptor closes the ordinary hazard: no rename,
    /// replacement or symlink swap underneath the path can put a different FILE
    /// between two measurements. It does NOT establish that the file's contents
    /// held still — the same inode can be written in place through another
    /// descriptor — and this build does not claim it does.
    ///
    /// **And one narrowing this build owes out loud.** The design asks for the
    /// digest to be taken through the descriptor that is then SPAWNED, which
    /// would close the window between the measurement and the exec as well.
    /// `RealProcessControl` spawns by absolute pathname, and moving it to
    /// descriptor execution is a change to the launch of every dispatch rather
    /// than to this slice — so what is bought here is the file identity of the
    /// measurement itself, and the microseconds between it and the exec remain
    /// same-uid sabotage, which ADR 002 clause 10 puts outside v1.
    static func digest(of path: String) -> String {
        let descriptor = open(path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return unreadable }
        defer { close(descriptor) }

        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let got = buffer.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, $0.count)
            }
            if got < 0 {
                // A signal delivered mid-read is not an answer about the image.
                if errno == EINTR { continue }
                return unreadable
            }
            if got == 0 { break }
            hasher.update(data: Data(buffer[0..<got]))
        }
        return "sha256:" + hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: The commitment a configured value enters the fingerprint as

/// A keyed digest of a value cowork may compare and may not write down.
///
/// Round 1's finding 2: comparing only the POINTER misses the change the design
/// itself calls material — one account's key at the first dispatch and another's
/// at the follow-up is a different account under an unchanged name, and cowork
/// would have said "no change". So the value is committed to under a key cowork
/// mints per records root and keeps out of every record:
///
/// ```
///   equality is decidable          a rotated value reads as the change it is
///   the secret is not recoverable  from anything that was stored
///   the caller is ASKED            rather than surprised
/// ```
///
/// PER RECORDS ROOT, because that is the scope the comparison spans: the
/// predecessor's commitment is written into its record by one process and
/// recomputed by another, hours later, and a key that did not outlive the
/// process would make every follow-up read as a rotation.
struct ContinuationCommitment: Sendable {
    private let key: [UInt8]

    private init(key: [UInt8]) {
        self.key = key
    }

    /// The commitment to one value, bound to the NAME it was configured under.
    ///
    /// The name is in the message rather than only in the map key, so moving a
    /// value from one entry to another is a change and not a pair of
    /// coincidences that cancel out.
    func to(_ value: String, named name: String) -> String {
        var message = [UInt8]()
        message += Array("cw-commitment-v1|".utf8)
        message += Array("\(name.utf8.count):".utf8)
        message += Array(name.utf8)
        message += Array("|\(value.utf8.count):".utf8)
        message += Array(value.utf8)
        let code = HMAC<SHA256>.authenticationCode(for: Data(message),
                                                   using: SymmetricKey(data: Data(key)))
        return code.map { String(format: "%02x", $0) }.joined()
    }

    /// This records root's key, minted once and read back thereafter.
    ///
    /// Hidden, so the store's own enumeration passes over it exactly as it
    /// passes over `.epochs` and `.committed`, and 0600, because a key another
    /// account can read is a key that decides nothing.
    ///
    /// A root cowork cannot keep a key under gets a per-process one instead.
    /// That is the conservative failure and not a silent one: commitments stop
    /// matching across processes, so every follow-up across a restart is REFUSED
    /// with a diff rather than admitted on a comparison nobody could make.
    static func minted(under root: URL?) -> ContinuationCommitment {
        guard let root else { return ContinuationCommitment(key: fresh()) }
        let file = root.appendingPathComponent(".continuation-key").path
        if let existing = held(at: file) { return ContinuationCommitment(key: existing) }

        // O_EXCL, so two stations coming up over one root cannot both believe
        // they minted it — the loser reads the winner's key rather than writing
        // a second one over it.
        let minted = fresh()
        let descriptor = open(file, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        if descriptor >= 0 {
            defer { close(descriptor) }
            _ = minted.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
            return ContinuationCommitment(key: minted)
        }
        return ContinuationCommitment(key: held(at: file) ?? minted)
    }

    private static func held(at path: String) -> [UInt8]? {
        guard let bytes = FileManager.default.contents(atPath: path),
              bytes.count == 32 else { return nil }
        return [UInt8](bytes)
    }

    private static func fresh() -> [UInt8] {
        SymmetricKey(size: .bits256).withUnsafeBytes { [UInt8]($0) }
    }
}
