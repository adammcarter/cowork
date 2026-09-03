import Foundation

/// WHAT A WORKER PRODUCED, AT AN ADDRESS.
///
/// A dispatch's transcript is exactly the thing MCP resources are for: a
/// durable object with a name a client can hold, read, and read again — rather
/// than an answer it has to spend a tool call and a cursor walk to assemble.
///
/// ```
///   cowork://dispatch/{id}/{channel}
///            └───┬──┘ └┬┘  └───┬───┘
///                │     │       └── `stdout` or `stderr`. never a merged view:
///                │     │           cowork observed no ordering ACROSS two
///                │     │           descriptors and will not invent one.
///                │     └── the identifier cowork minted. never a caller's.
///                └── the kind of thing being addressed. one kind today, and
///                    the segment is there so a second kind can arrive without
///                    changing what these addresses mean.
/// ```
///
/// **The address names one thing and goes on naming it.** A dispatch seals
/// exactly once — `Registry.seal` refuses a capture that is not still `active`,
/// and "one that has already sealed is immutable by construction" — so the bytes
/// behind an address never change under a reader. The generation travels in
/// every answer anyway, because that invariant is worth being able to CHECK
/// rather than merely to rely on.
///
/// **What happens after a purge.** The bytes go; the address does not. A
/// dispatch record survives for ever — what it was, when it ran, which backend
/// took it and how it ended — and only the transcript is subject to the ceiling
/// and the age. So a purged address stays a real address and answers
/// `state: purged / reason: generation_deleted`, in the same words
/// `dispatch_output` uses.
///
/// **It also stays LISTED, and that is a decision rather than an oversight.**
/// Nothing rewrites a record when its generation is reclaimed — each one goes on
/// naming the generation it sealed, which is what keeps both retention rules'
/// reach to the transcript alone. So:
///
/// ```
///   LISTED     the RECORD says it sealed          one decode per candidate
///   READABLE   the generation file is still there one OPEN per candidate
/// ```
///
/// Closing that gap would mean opening a generation for every candidate on every
/// listing call, and the answer it bought would be stale before a client could
/// use it: the ceiling and the age can take a generation between the listing and
/// the read. So the listing is honest about being record-driven, the template
/// says a listed address may still read `purged`, and the READ is where the
/// question is actually answered.
///
/// **This is a second door onto bytes `dispatch_output` already serves, and it
/// is not a second implementation.** Both go through `OutputPages.read`, which
/// decides the slice once. Two doors that computed their own arithmetic would
/// eventually disagree about what a worker said, and a caller comparing them
/// would have nothing to tell design from defect — which is the exact failure
/// `served: transcript` was added to name.
public struct TranscriptResources: Sendable {
    private let records: FileSystemDispatchRecords
    private let pages: OutputPages
    /// The root this listing's continuations are minted against, resolved once.
    /// A token minted over one records root is refused by another, exactly as
    /// `dispatch_list`'s is.
    private let rootIdentity: String

    public init(records: FileSystemDispatchRecords, pages: OutputPages) {
        self.records = records
        self.pages = pages
        rootIdentity = records.rootDirectory.standardizedFileURL
            .resolvingSymlinksInPath().path
    }

    // MARK: The address

    /// Cowork's own scheme. A resource URI is opaque to the protocol, so the
    /// scheme is where a client learns whose address it is holding — and a
    /// server answering `file:` or `http:` addresses would be claiming to serve
    /// somebody else's namespace.
    public static let scheme = "cowork"
    private static let kind = "dispatch"

    /// One channel of one dispatch, named.
    public struct Address: Equatable, Sendable {
        public let id: DispatchID
        public let source: OutputSource
    }

    /// The address of one channel of one dispatch.
    public static func address(of id: DispatchID, _ source: OutputSource) -> String {
        "\(scheme)://\(kind)/\(id.value)/\(source.rawValue)"
    }

    /// The address a string names, or `nil` for a string that is not one.
    ///
    /// **The identifier's SHAPE is checked here, and that is a boundary rather
    /// than a nicety.** Cowork mints every identifier and a caller supplies
    /// none, so a string that could not be one cannot name a transcript — and
    /// refusing it here means no path is ever built out of a segment somebody
    /// else chose. `../../etc/passwd` is not a dispatch that is missing; it is
    /// not an address, and nothing is opened to find that out.
    public static func parse(_ uri: String) -> Address? {
        let prefix = "\(scheme)://\(kind)/"
        guard uri.hasPrefix(prefix) else { return nil }
        let rest = uri.dropFirst(prefix.count)
        let parts = rest.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let identifier = String(parts[0])
        guard Listing.isDispatchIdentifier(identifier),
              let source = OutputSource(rawValue: String(parts[1])) else { return nil }
        return Address(id: DispatchID(value: identifier), source: source)
    }

    // MARK: What a read can come to

    /// The caller asked for something cowork will not do, and nothing happened.
    ///
    /// Three refusals rather than one, because a client branches differently on
    /// each: a malformed address is the caller's to fix, a missing dispatch is a
    /// fact about this machine, and an unreadable record is COWORK failing at
    /// its own job — never the caller's to correct.
    public enum Refused: Error, Equatable, Sendable {
        case notAnAddress(String)
        case noSuchDispatch(String)
        /// The record is there and cowork cannot make sense of it. A FAULT and
        /// never a refusal, exactly as on `dispatch_output`.
        case unreadableRecord(String)
        case cursorInvalid(String)

        public var message: String {
            switch self {
            case let .notAnAddress(uri):
                """
                `\(uri)` is not an address cowork serves. A worker's transcript is \
                `cowork://dispatch/<id>/<channel>`, where the id is one cowork minted and \
                the channel is `stdout` or `stderr`. `resources/templates/list` carries \
                the grammar.
                """
            case let .noSuchDispatch(id):
                "no such dispatch: \(id)"
            case let .unreadableRecord(why):
                "the dispatch could not be read: \(why)"
            case let .cursorInvalid(why):
                "cursorInvalid: \(why)"
            }
        }

        /// The JSON-RPC code this refusal travels under.
        ///
        /// `-32002` is the spec's resource-not-found; the SDK has no case for
        /// it and a server code is exactly how one is spelled. It matters that
        /// it is not `-32602`: "that is not an address" and "there is no such
        /// transcript" are answered by a client differently, and a build that
        /// collapsed them would have a caller re-checking its URI grammar over
        /// a dispatch that had simply been forgotten.
        public var code: Int {
            switch self {
            case .notAnAddress, .cursorInvalid: -32602
            case .noSuchDispatch: -32002
            case .unreadableRecord: -32603
            }
        }
    }

    /// The payload of a read, carried the way the bytes actually are.
    ///
    /// **The distinction is the point, not an optimisation.** Invalid UTF-8 in a
    /// worker's output is the ordinary case rather than an edge one — a progress
    /// bar, a binary blob, a tail cut mid-scalar — and MCP resource contents
    /// already distinguish `text` from `blob`. Using that is how the bytes
    /// survive; converting them to a string with replacement characters is
    /// exactly the quiet lossiness ADR 020 clause 9 forbids.
    public enum Payload: Equatable, Sendable {
        case text(String)
        case bytes(Data)

        /// What the header calls this, in the word `dispatch_output` already
        /// uses for the same question.
        var contentEncoding: String {
            switch self {
            case .text: "none"
            case .bytes: "base64"
            }
        }

        var mimeType: String {
            switch self {
            case .text: TranscriptResources.textMimeType
            case .bytes: TranscriptResources.byteMimeType
            }
        }
    }

    /// One answer: cowork's own account, and — only when there is a transcript
    /// to serve — the bytes.
    ///
    /// **`payload == nil` is load-bearing.** It is what tells `purged` from a
    /// channel the worker never wrote to: one has NO payload and one has an
    /// EMPTY payload. A build that answered both with nothing would make "the
    /// bytes were taken away" indistinguishable from "there was never anything",
    /// and a caller acts on those differently — told the first, they stop
    /// looking; told the second, they know there was never anything to find.
    public struct Read: Equatable, Sendable {
        public let uri: String
        public let header: String
        public let payload: Payload?
    }

    public static let textMimeType = "text/plain; charset=utf-8"
    public static let byteMimeType = "application/octet-stream"

    // MARK: Reading

    /// One transcript, at its address.
    ///
    /// The BOUND is `OutputPages.standardPage` — the same slice a caller who
    /// named no `max_bytes` gets from `dispatch_output`, and for the same
    /// reason: a resource read has no arguments at all, so a caller has asked
    /// cowork for a transcript and not for a megabyte in one message. It is not
    /// `Transcript.budget`, which bounds the two thousand bytes a RECORD
    /// retains; the whole reason this surface and `dispatch_output` exist is
    /// that those are the wrong two thousand bytes for a worker that emits fifty
    /// megabytes and fails.
    ///
    /// **When the transcript is larger than the bound the answer SAYS SO**, in
    /// `whole: false`, in an exact `bytes-withheld` count, and in a `next:` call
    /// that reaches the rest. A read that silently served a tail would be worse
    /// than one that refused: a caller reading a truncated transcript as the
    /// whole of it concludes the worker never said the thing it said.
    public func read(_ uri: String) throws(Refused) -> Read {
        guard let address = Self.parse(uri) else { throw .notAnAddress(uri) }

        let reading: OutputPages.Reading
        do {
            reading = try pages.read(OutputPages.Request(id: address.id, source: address.source))
        } catch {
            switch error {
            case let .noSuchDispatch(id): throw .noSuchDispatch(id)
            case let .unreadableRecord(why): throw .unreadableRecord(why)
            // The remaining refusals are about arguments this surface never
            // sends — a page size, a view, a continuation. They are
            // unreachable here rather than ignored, and a build that started
            // sending them would meet them named.
            default: throw .unreadableRecord("\(error.message)")
            }
        }

        switch reading {
        case let .unreadable(state, reason):
            var lines = ["state: \(state)"]
            if let reason { lines.append("reason: \(reason)") }
            return Read(uri: uri, header: lines.joined(separator: "\n"), payload: nil)
        case let .served(served):
            return Read(uri: uri, header: header(of: served, at: address),
                        payload: Self.payload(of: served.bytes))
        }
    }

    /// Text when the bytes ARE text, and bytes when they are not. Strict first,
    /// always: a lossy decode always succeeds, and trying it first is how the
    /// difference gets swallowed.
    private static func payload(of bytes: Data) -> Payload {
        if let text = String(bytes: bytes, encoding: .utf8) { return .text(text) }
        return .bytes(bytes)
    }

    /// Cowork's own account of the slice — and NOTHING anybody else wrote.
    ///
    /// The first eleven fields are `OutputPages.account`'s, so a caller reading
    /// one door after the other does not learn two grammars. What is added is
    /// the SLICE account, which `dispatch_output` has no need of because its
    /// caller chose the size.
    private func header(of served: OutputPages.Served, at address: Address) -> String {
        // The shared account, as ENTRIES. This door serves text and only text —
        // an MCP resource carries contents rather than structured content — so
        // it folds them, exactly as `dispatch_output`'s text view does. Which
        // is the point: three views, one value, and no second spelling of a
        // field anywhere between them.
        var fields = OutputPages.account(of: served)
        fields.append(.field("bytes-served", .count(served.bytes.count)))
        fields.append(.field("bytes-withheld", .count(served.withheldBytes)))
        // WHICH END. The end of a worker's answer is where the failure is, so
        // the tail is what a bound keeps — and a caller who is not told which
        // end they were given cannot know where to look for the rest.
        fields.append(.field("served-from", .exact("tail")))
        fields.append(.field("whole", .flag(served.isWhole)))
        fields.append(.field("content-encoding",
                             .exact(Self.payload(of: served.bytes).contentEncoding)))
        // ONLY when something was withheld, and it is a whole call rather than
        // prose: the cursor is opaque and generation-bound, so a caller cannot
        // compose this one for themselves. Its absence is how a read says the
        // transcript arrived whole.
        if let cursor = served.cursor {
            fields.append(.field("next", .exact(DispatchStatus.call(
                CoworkTool.output.name,
                ["id": address.id.value,
                 "source": address.source.rawValue,
                 "cursor": cursor]))))
        }
        return Answer(fields).text
    }

    // MARK: Listing

    /// One row of the listing.
    ///
    /// **Every word of it is cowork's own**, beside an identifier cowork minted
    /// and a channel name from a closed vocabulary. Not one byte comes from a
    /// worker or from the caller that started it — no task, no intent, no tag.
    ///
    /// That is a decision rather than an omission. A resource's name and title
    /// are rendered by clients as UI chrome, in contexts whose escaping
    /// conventions cowork does not know; `dispatch_list` already renders another
    /// caller's words safely, through an escaper built for exactly that, and it
    /// is where finding work by what it is FOR belongs. Here the hostile-content
    /// class is removed rather than defended against.
    public struct Listed: Equatable, Sendable {
        public let uri: String
        public let name: String
        public let title: String
        public let description: String
        public let mimeType: String
    }

    /// One page of the listing, and — only when more remain — the continuation.
    /// The cursor's absence is how a traversal ends, exactly as on every other
    /// paged surface here.
    public struct Page: Equatable, Sendable {
        public let resources: [Listed]
        public let nextCursor: String?
    }

    /// How many TRANSCRIPTS one page carries. Two resources each, so a full page
    /// is a hundred rows.
    ///
    /// A number, because `resources/list` takes no arguments but a cursor: there
    /// is no `scope`, no filter and no row cap for a caller to choose, so the
    /// bound has to be cowork's. It is chosen against the answer's SIZE — a row
    /// is a URI, two short labels and one shared sentence — rather than against
    /// the root's, which on a machine that has run ten thousand workers is not
    /// an answer anybody can use.
    public static let transcriptsPerPage = 50

    /// How many records one call will decode looking for sealed ones.
    ///
    /// Without it, a root full of live or unsealed dispatches would be walked
    /// whole in one call for a page of nothing — the same unbounded scan
    /// `dispatch_list`'s filtered walk has an examination ceiling for. Spending
    /// it returns an EMPTY page WITH a continuation, which is progress and not a
    /// stall: the next call resumes where this one stopped looking.
    public static let recordsExaminedPerPage = 512

    /// GLOBAL, and there is no other choice to make.
    ///
    /// `dispatch_list` requires a scope because a caller can want either view
    /// and neither is safe to assume. `resources/list` has nowhere to put that
    /// question, so cowork answers the one that is true of the DISK: a sealed
    /// transcript under this root is readable whoever started it, including a
    /// cowork that has since died. Narrowing to this session would hide a dead
    /// predecessor's transcripts behind a word nobody typed.
    public func page(after token: String? = nil) throws -> Page {
        let resumeAfter = try token.map(resumePoint(of:))

        // Enumerate, validate, sort, seek — the same walk `dispatch_list` makes,
        // and deliberately the same ORDER: lexical over the identifier's bytes,
        // which is what every process over this root computes identically.
        var candidates = try records.identifiers()
            .filter { Listing.isDispatchIdentifier($0.value) }
        candidates.sort { Listing.precedesByBytes($0.value, $1.value) }
        if let resumeAfter {
            candidates.removeAll { !Listing.precedesByBytes(resumeAfter, $0.value) }
        }

        var rows: [Listed] = []
        var listed = 0
        var examined = 0
        var index = 0
        var lastCrossed: String?
        while index < candidates.count {
            if listed >= Self.transcriptsPerPage { break }
            if examined >= Self.recordsExaminedPerPage { break }
            let candidate = candidates[index]
            index += 1
            examined += 1
            lastCrossed = candidate.value
            // A record another process removed between the enumeration and this
            // read is simply absent, exactly as the weak-consistency contract
            // says. A record cowork cannot decode is passed over here too: one
            // damaged record must not cost a caller the whole listing, and
            // `resources/read` on its address still reports the fault by name.
            guard let record = try? records.record(candidate),
                  case .sealed = record.capture else { continue }
            // The RECORD's word and never a look at the disk. A stat per
            // candidate would be an open per dispatch on every listing, and the
            // answer it bought would be stale by the time a client used it —
            // the ceiling and the age can take a generation between this call
            // and the next. So a listed address may still read `purged`, and
            // the template says so.
            rows.append(listing(candidate, .standardOutput))
            rows.append(listing(candidate, .standardError))
            listed += 1
        }

        let more = index < candidates.count
        return Page(resources: rows, nextCursor: more ? lastCrossed.map(mint(after:)) : nil)
    }

    private func listing(_ id: DispatchID, _ source: OutputSource) -> Listed {
        Listed(uri: Self.address(of: id, source),
               name: "\(id.value) \(source.rawValue)",
               title: "\(source.rawValue) of \(id.value)",
               description: Self.rowDescription,
               mimeType: Self.byteMimeType)
    }

    /// One sentence, the same on every row. The teaching prose lives on the
    /// TEMPLATE, which appears once — a paragraph repeated across a hundred rows
    /// is a hundred copies of one fact and the largest thing in the answer.
    private static let rowDescription =
        "The sealed transcript of this worker's channel, as it was captured. "
        + "Bounded to its last \(OutputPages.standardPage) bytes; the read says what it withheld."

    // MARK: The template

    /// The grammar, served once, for every address the listing did not carry.
    ///
    /// **Not decoration.** On a busy machine almost every readable transcript is
    /// off the first page, and a caller that has just been handed an identifier
    /// by `dispatch_start` should not have to list anything to read what its
    /// worker said. The template is what lets them build the address.
    public struct Template: Equatable, Sendable {
        public let uriTemplate: String
        public let name: String
        public let title: String
        public let description: String
        public let mimeType: String
    }

    public static let template = Template(
        uriTemplate: "\(scheme)://\(kind)/{id}/{channel}",
        name: "dispatch-transcript",
        title: "What a worker said",
        description: """
        A finished worker's sealed transcript, at an address. `id` is a dispatch identifier \
        exactly as `dispatch_start` returned it; `channel` is `stdout` or `stderr` — there \
        is no merged view, because cowork observed no ordering across two descriptors and \
        will not invent one.

        The read carries cowork's own account first and the bytes second: text when they \
        are text, and a base64 blob when they are not, rather than a lossy conversion. It \
        serves the LAST \(OutputPages.standardPage) bytes — the end of an answer is where \
        the failure is — and says `whole: false` with an exact withheld count and a `next:` \
        call when there was more. `dispatch_output` is that call: it pages the rest, \
        backwards, a slice at a time.

        Four answers and never fewer. A transcript that sealed reads `available`. A worker \
        still running reads `not_ready` — nothing is published until it seals. A generation \
        the retention ceiling or the age rule took away reads `purged` / \
        `generation_deleted`, and carries no payload at all, which is what tells it apart \
        from a channel the worker never wrote to: that one is `available` with zero bytes. \
        A dispatch nobody wrote down is refused.

        Only transcripts that have sealed are listed, and a listed address may still read \
        `purged` — the bytes can go between a listing and a read. The address survives \
        either way: what a dispatch WAS is kept for ever, and only its transcript expires.
        """,
        mimeType: byteMimeType)

    // MARK: The continuation

    /// The version word this build's listing continuations carry. Its own,
    /// sharing nothing with `dispatch_list`'s or `dispatch_tags`': a token that
    /// could be resumed by the wrong walk is a caller reading a different
    /// question's answer.
    private static let cursorVersion = "cw-res-1"

    private func mint(after identifier: String) -> String {
        Self.base64URL("\(Self.cursorVersion)\n\(rootIdentity)\n\(identifier)")
    }

    /// The identifier a valid token resumes after — or `cursorInvalid`, by name,
    /// with the reason.
    ///
    /// Refused rather than quietly restarted at the beginning, and refused
    /// rather than quietly followed to wherever it happens to point. Both wrong
    /// answers are silent, which is why the refusal has a name.
    private func resumePoint(of token: String) throws -> String {
        guard let decoded = Self.fromBase64URL(token) else {
            throw Refused.cursorInvalid(
                "the token does not decode into a continuation cowork mints")
        }
        let fields = decoded.split(separator: "\n", omittingEmptySubsequences: false)
        guard fields.count == 3 else {
            throw Refused.cursorInvalid(
                "the token does not carry the three fields a continuation has")
        }
        guard String(fields[0]) == Self.cursorVersion else {
            throw Refused.cursorInvalid(
                "the token was minted by a build, or a surface, whose continuations this "
                + "one does not read")
        }
        guard String(fields[1]) == rootIdentity else {
            throw Refused.cursorInvalid("the token was minted against a different records root")
        }
        let identifier = String(fields[2])
        guard Listing.isDispatchIdentifier(identifier) else {
            throw Refused.cursorInvalid("the token does not end on a dispatch identifier")
        }
        return identifier
    }

    /// Base64 with the URL-safe alphabet and no padding: a token that travels as
    /// one word through JSON, shells and logs without an escape in sight.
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
