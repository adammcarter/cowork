import Foundation

/// Reading a sealed generation, one page at a time, by channel, tail-first.
///
/// `status` hands back the last two thousand bytes of a worker's answer. For a
/// worker that emits fifty megabytes and fails that is the wrong two thousand
/// bytes, and reading the rest is what this exists for.
///
/// What it is NOT is the other half of the design five rounds of review
/// deleted. There is no live follow, no moving cursor, no `since_sequence`, no
/// turn filter and no content search — every one of those generated a critical
/// finding, and each is refused by name rather than left unimplemented.
/// Watching a running worker is `wait`'s job.
public struct OutputPages: Sendable {
    private let records: any DispatchRecords
    /// Where the bytes live. The same root the records do, because one records
    /// root is one trust domain.
    private let root: URL

    public init(records: any DispatchRecords, root: URL) {
        self.records = records
        self.root = root
    }

    /// The caller asked for something cowork will not do, and nothing happened.
    public enum Refused: Error, Equatable, Sendable {
        case noSuchDispatch(String)
        /// The record is there and cowork cannot make sense of it. A FAULT and
        /// never a refusal: the caller's request was fine and cowork could not
        /// do its part — and "this never happened" and "cowork cannot tell you
        /// what happened" are different answers, only one of which is true.
        case unreadableRecord(String)
        case unknownSource(String)
        case unusablePageSize(Int)
        case unknownView(String)
        /// A continuation cowork will not read as a position. Every one of them
        /// is the same class of mistake — a token that is not this dispatch's,
        /// not this channel's, or not the one cowork issued — and each says
        /// which.
        case cursorInvalid(String)

        public var message: String {
            switch self {
            case let .noSuchDispatch(id):
                "no such dispatch: \(id)"
            case let .unreadableRecord(why):
                "the dispatch could not be read: \(why)"
            case let .unknownSource(named):
                """
                output reads one channel at a time: `stdout` or `stderr`. `\(named)` is \
                neither, and there is no merged view — cowork observed no ordering across \
                two descriptors, so offering one would invent an interleaving nobody saw.
                """
            case let .unusablePageSize(bytes):
                """
                output needs max_bytes between 1 and \(OutputPages.largestPage); \(bytes) \
                is not a page size. Zero returns nothing for ever, a negative one means \
                nothing at all, and cowork will not put a whole generation in one message.
                """
            case let .unknownView(named):
                """
                output serves `bytes` and `text`; `\(named)` is neither. `bytes` is the \
                payload base64-encoded under an explicit encoding, and `text` is a clearly \
                marked lossy rendering of it.
                """
            case let .cursorInvalid(why):
                "cursorInvalid: \(why)"
            }
        }

        /// One stable word a client can branch on. The transport has only
        /// "this is an error", so without this the difference between "your
        /// request was wrong" and "cowork broke" survives only in prose.
        public var kind: String {
            if case .unreadableRecord = self { return "fault" }
            return "refused"
        }
    }

    /// What a caller asks for.
    public struct Request: Equatable, Sendable {
        public let id: DispatchID
        public let source: OutputSource
        public let cursor: String?
        public let maxBytes: Int?
        public let asText: Bool

        public init(id: DispatchID, source: OutputSource, cursor: String? = nil,
                    maxBytes: Int? = nil, asText: Bool = false) {
            self.id = id
            self.source = source
            self.cursor = cursor
            self.maxBytes = maxBytes
            self.asText = asText
        }
    }

    /// How much one page carries when the caller named no size.
    ///
    /// A number rather than the whole channel: a page has to fit in one
    /// message, and a caller that said nothing has not asked cowork to put a
    /// megabyte in one.
    public static let standardPage = 65536
    /// The most a caller may ask for in one page.
    public static let largestPage = 1 << 20

    /// WHAT `dispatch_output` ANSWERS WITH, as data.
    ///
    /// `state` is the one key every answer has, because six of the seven answers
    /// this tool can give are a state and nothing else: not ready, not sealed,
    /// capture disabled, purged, unavailable, a legacy record that captured
    /// nothing. Only `available` carries a page.
    public static var schema: AnswerSchema {
        AnswerSchema([
            .init("state", .string, required: true),
            .init("reason", .string),
            .init("generation", .string),
            .init("source", .string),
            .init("end", .string),
            .init("errno", .number),
            .init("suffix", .string),
            .init("bytes-read", .string),
            .init("bytes-retained", .string),
            .init("bytes-evicted", .string),
            .init("redactions", .number),
            .init("served", .string),
            .init("content-encoding", .string),
            // The base64 payload, byte for byte what the text carries.
            .init("content", .string),
            // The lossy view, and the marker that says it is one.
            .init("replaced", .boolean),
            .init("text", .string),
            // ABSENT is how a traversal ends.
            .init("cursor", .string),
        ])
    }

    /// One page of one channel of one dispatch.
    public func page(_ request: Request) throws(Refused) -> String {
        try answer(request).text
    }

    /// The same page as the ONE VALUE both views come off.
    ///
    /// The base64 payload and the continuation are the two things this surface
    /// exists to carry, and both travel as `exact` strings: the encoding is
    /// cowork's own, so there is nothing to render and nothing to escape, and a
    /// structured view that transformed either would be a page a caller could
    /// not decode or resume from.
    public func answer(_ request: Request) throws(Refused) -> Answer {
        // Three answers and never two. "This never happened" and "cowork cannot
        // tell you what happened" are different statements and only one of them
        // is true — and neither is "the worker said nothing", which is what a
        // collapsed answer here would look like from the outside.
        let found: DispatchRecord?
        do {
            found = try records.record(request.id)
        } catch {
            throw .unreadableRecord("\(error)")
        }
        guard let record = found else { throw .noSuchDispatch(request.id.value) }
        if let size = request.maxBytes,
           size < 1 || size > Self.largestPage {
            throw .unusablePageSize(size)
        }
        // The continuation is validated against THIS request before anything is
        // read: a token from another dispatch or another channel is refused for
        // what it is, rather than being followed into whatever happens to sit
        // at that offset in a different file.
        var resuming: OutputCursor?
        if let token = request.cursor {
            guard let cursor = OutputCursor.decoded(token) else {
                throw .cursorInvalid("the continuation was not one cowork issued")
            }
            guard cursor.dispatch == request.id.value else {
                throw .cursorInvalid("that continuation belongs to another dispatch")
            }
            guard cursor.source == request.source.rawValue else {
                throw .cursorInvalid("that continuation belongs to the other channel")
            }
            resuming = cursor
        }

        switch record.capture {
        case .none:
            // No capture field at all: a record written by a build that
            // captured nothing. Reading it as empty would invent an
            // end-of-file and a zero byte count for a channel nobody watched.
            return Self.rendered(["state": "legacy_not_captured"])
        case .active:
            // Both facts, never one. A worker can close both its channels in
            // its first second and then compute for an hour, so end-of-file
            // alone would publish a running dispatch's output — which is the
            // boundary the sealed-only shape exists to hold.
            guard record.state.isTerminal else {
                return Self.rendered(["state": "not_ready"])
            }
            return Self.rendered(["state": "unavailable", "reason": "not_sealed"])
        case let .disabled(reason):
            return Self.rendered(["state": "capture_disabled", "reason": reason])
        case let .unavailable(reason):
            return Self.rendered(["state": "unavailable", "reason": reason])
        case let .sealed(generation):
            if let cursor = resuming, cursor.generation != generation {
                return Self.rendered(["state": "purged", "reason": "generation_deleted"])
            }
            guard let manifest = OutputGeneration.manifest(generation, of: request.id,
                                                           under: root),
                  let bytes = OutputGeneration.bytes(of: request.source, in: manifest,
                                                     of: request.id, under: root) else {
                // It was there and it is not. An administrative loss, in those
                // words: answering like the end of a traversal would tell a
                // caller they had read everything.
                return Self.rendered(["state": "purged", "reason": "generation_deleted"])
            }
            return served(request, generation: generation,
                          extent: manifest.extent(of: request.source), bytes: bytes,
                          from: resuming)
        }
    }

    /// The page itself, sliced tail-first out of an immutable extent.
    private func served(_ request: Request, generation: String,
                        extent: OutputGeneration.SourceExtent, bytes: Data,
                        from resuming: OutputCursor?) -> Answer {
        // Tail-first, for the reason the retention scar records: a worker that
        // echoes its own prompt puts the caller's own words at the head, and
        // the failure is at the END essentially by definition. So the cursor
        // counts DOWN — it names where the page already served began, and the
        // next page is what sits before it.
        let end = resuming.map { min($0.position, bytes.count) } ?? bytes.count
        let size = request.maxBytes ?? Self.standardPage
        let start = max(0, end - size)
        let slice = bytes[bytes.startIndex.advanced(by: start)..<bytes.startIndex.advanced(by: end)]

        var fields: [Answer.Entry] = [
            .field("state", .exact("available")),
            .field("generation", .exact(generation)),
            .field("source", .exact(request.source.rawValue)),
            .field("end", .exact(extent.end)),
        ]
        if let number = extent.errno { fields.append(.field("errno", .count(Int(number)))) }
        fields.append(.field("suffix",
                             .exact(extent.ending.suffixIsComplete ? "complete" : "unknown")))
        fields.append(.field("bytes-read", .exact("\(extent.bytesRead)")))
        fields.append(.field("bytes-retained", .exact("\(extent.length)")))
        fields.append(.field("bytes-evicted", .exact("\(extent.bytesEvicted)")))
        // ADR 006 clause 7's second half, in BOTH views: the bytes served are
        // redacted whichever view served them, so a caller reading either is
        // owed the same fact. A count and never a sample — nothing about the
        // value's bytes, its head or its length travels beside it, because
        // logging the value to prove the redaction is what the clause ends by
        // forbidding.
        //
        // The CHANNEL's count rather than this page's. The replacement happened
        // before these bytes were sealed, so a page cannot tell which of them
        // fell in its own slice — and a number that shrank as a caller paged
        // backwards would be a different claim on every page.
        fields.append(.field("redactions", .count(extent.redactions ?? 0)))
        // WHICH ANSWER THIS SURFACE IS SERVING, in the same word `status` uses
        // for the same question.
        //
        // ALWAYS `transcript`, and that is a fact about this tool rather than a
        // constant nobody thought about: a page serves the SEALED GENERATION,
        // which is the guardian's raw capture as the worker wrote it. No
        // extractor reaches it. `status` renders the RETAINED output, which an
        // extractor may have replaced, and it says `extracted_answer` when one
        // did — so two readings that agree here really are the same bytes, and
        // two that differ have said out loud that they differ.
        //
        // Measured against the built binary at `ba886c6`: for one settled
        // `stream_json_result` dispatch this surface served 258 bytes and
        // `status` served 48, and nothing on either named the difference.
        fields.append(.field("served", .exact("transcript")))

        var text: String?
        if request.asText {
            // The derived view is allowed to be lossy. It is not allowed to be
            // QUIETLY lossy: ADR 020 clause 9 forbids replacement without a
            // marker, not the replacement itself.
            let strict = String(bytes: slice, encoding: .utf8)
            fields.append(.field("content-encoding", .exact("none")))
            fields.append(.field("replaced", .flag(strict == nil)))
            text = strict ?? String(decoding: slice, as: UTF8.self)
        } else {
            // Base64 under an explicit encoding, because JSON cannot carry
            // arbitrary bytes as a string and a per-page decode would emit
            // replacement characters wherever a scalar spans two pages.
            //
            // The SAME base64 in both views, byte for byte. It is cowork's own
            // encoding of the worker's bytes, so it is `exact`: a structured
            // view that escaped, framed or re-encoded it would be a page that
            // does not decode.
            fields.append(.field("content-encoding", .exact("base64")))
            fields.append(.field("content", .exact(Data(slice).base64EncodedString())))
        }
        // One `cursor` line, at the end, and ONLY when more remains: its
        // absence is how a traversal ends.
        if start > 0 {
            fields.append(.field("cursor",
                                 .exact(OutputCursor(dispatch: request.id.value,
                                                     generation: generation,
                                                     source: request.source.rawValue,
                                                     position: start).token)))
        }
        if let text { fields.append(.fenced("text", text)) }
        return Answer(fields)
    }

    private static func rendered(_ fields: [String: String]) -> Answer {
        // `state` first, always: it is the word a caller branches on before
        // reading anything else.
        let order = ["state", "reason"]
        return Answer(order.compactMap { key in
            fields[key].map { Answer.Entry.field(key, .exact($0)) }
        })
    }
}

/// A continuation: opaque to the caller, and bound to everything that decides
/// what it means.
///
/// Sealing removes the hard half of paging — the generation is immutable, so no
/// append can move a ceiling underneath a reader. It does not remove the other
/// half. An immutable generation is not an IMMORTAL one, so the token names its
/// GENERATION rather than assuming the only one, and a resume that cannot find
/// that generation says so in those words.
///
/// It is authenticated rather than merely parsed. A build that read a mutated
/// cursor as a position would let a caller name a raw offset into a file, which
/// is the one thing an opaque token exists to prevent — so the checksum comes
/// last, where an edit to any character of the token breaks it.
struct OutputCursor: Equatable, Codable {
    let dispatch: String
    let generation: String
    let source: String
    /// Where the page already served BEGAN. The next page is what sits before
    /// it, and zero is the head of the channel — which is why a cursor is
    /// issued only while it is above zero.
    let position: Int

    var token: String {
        guard let body = try? JSONEncoder().encode(self) else { return "" }
        let encoded = body.base64EncodedString()
        return "\(encoded).\(String(format: "%016llx", OutputGeneration.checksum(Data(encoded.utf8))))"
    }

    static func decoded(_ token: String) -> OutputCursor? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let encoded = String(parts[0])
        guard String(format: "%016llx", OutputGeneration.checksum(Data(encoded.utf8)))
            == String(parts[1]) else { return nil }
        guard let body = Data(base64Encoded: encoded),
              let cursor = try? JSONDecoder().decode(OutputCursor.self, from: body),
              cursor.position >= 0 else { return nil }
        return cursor
    }
}
