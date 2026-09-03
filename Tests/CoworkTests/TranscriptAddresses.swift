import Foundation

// What the transcript-RESOURCE journeys need in one place: the address grammar,
// the two MCP calls that reach it, and the shape a read is read in.
//
// Shared rather than copied for the reason `OutputPages` and `PurgedGenerations`
// give — every helper here spells out a key or a URI, and two spellings would be
// two journeys able to disagree about what they read.

// MARK: The address

/// The address of one channel of one dispatch, spelled the way a caller spells
/// it.
///
/// Written HERE rather than taken from CoworkKit, deliberately: these journeys
/// drive the built binary over real stdio, and a suite that imported the
/// product's own constant would pass whatever the product renamed it to. The
/// scheme is a promise to callers, so the test states it independently.
func transcriptAddress(_ id: String, _ channel: String) -> String {
    "cowork://dispatch/\(id)/\(channel)"
}

// MARK: The shape a read is read in
//
// `resources/read` answers with a LIST of contents. Cowork returns one or two:
//
//     [0]  the header       always. `key: value` lines, the same grammar
//                           `dispatch_output` renders, so a caller reading one
//                           after the other does not learn two grammars.
//     [1]  the payload      ONLY when `state: available`. `text` when the bytes
//                           served are valid UTF-8, `blob` when they are not —
//                           never a lossy conversion.
//
// The header's first eleven fields are byte-identical in name and meaning to
// `dispatch_output`'s. What is added is the SLICE account: `bytes-served`,
// `bytes-withheld`, `served-from`, `whole`, and — only when `whole: false` — the
// `next:` call that pages the rest.

/// One `resources/read` answer, as a caller reads it.
struct ResourceRead {
    let fields: [String: String]
    /// The payload content item, if there was one.
    let payloadText: String?
    let payloadBlob: Data?
    let payloadMimeType: String?
    let headerMimeType: String?
    /// How many content items came back. Two for a served transcript, one for
    /// every honest refusal to serve one.
    let contentCount: Int
    /// The JSON-RPC error object, when the read was refused rather than answered.
    let error: [String: Any]?
    let raw: String

    subscript(_ key: String) -> String? { fields[key] }

    var state: String? { fields["state"] }
    var reason: String? { fields["reason"] }
    var generation: String? { fields["generation"] }
    var source: String? { fields["source"] }
    var whole: String? { fields["whole"] }
    var contentEncoding: String? { fields["content-encoding"] }
    var bytesServed: Int? { fields["bytes-served"].flatMap(Int.init) }
    var bytesWithheld: Int? { fields["bytes-withheld"].flatMap(Int.init) }
    var bytesRetained: Int? { fields["bytes-retained"].flatMap(Int.init) }
    var next: String? { fields["next"] }

    /// The bytes served, however they travelled. A caller comparing what two
    /// doors handed back compares THIS against `dispatch_output`'s decoded
    /// payload — which is the whole of the agreement being claimed.
    var payload: Data? {
        if let payloadBlob { return payloadBlob }
        return payloadText.map { Data($0.utf8) }
    }

    /// The read WITHOUT its payload, bounded — what a failure message quotes,
    /// because a payload can be sixty kilobytes and none of it says why an
    /// assertion failed.
    var summary: String {
        var lines = fields.keys.sorted().map { "\($0): \(fields[$0] ?? "")" }
        lines.append("contents: \(contentCount)")
        if let payloadText { lines.append("payload-text: <\(payloadText.utf8.count) bytes>") }
        if let payloadBlob { lines.append("payload-blob: <\(payloadBlob.count) bytes>") }
        if let error { lines.append("error: \(error)") }
        return String(lines.joined(separator: "\n").prefix(900))
    }

    init(_ reply: [String: Any]?) {
        guard let reply else {
            self.init(fields: [:], payloadText: nil, payloadBlob: nil, payloadMimeType: nil,
                      headerMimeType: nil, contentCount: 0, error: nil, raw: "<no reply>")
            return
        }
        // An error object carries `code` and `message` and no `contents`.
        guard let contents = reply["contents"] as? [[String: Any]] else {
            self.init(fields: [:], payloadText: nil, payloadBlob: nil, payloadMimeType: nil,
                      headerMimeType: nil, contentCount: 0, error: reply, raw: "\(reply)")
            return
        }
        var fields: [String: String] = [:]
        var headerMimeType: String?
        if let header = contents.first, let text = header["text"] as? String {
            headerMimeType = header["mimeType"] as? String
            for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                guard let field = keyedHeader(String(line)) else { continue }
                fields[field.key] = field.value
            }
        }
        let payload = contents.count > 1 ? contents[1] : nil
        self.init(fields: fields,
                  payloadText: payload?["text"] as? String,
                  payloadBlob: (payload?["blob"] as? String).flatMap { Data(base64Encoded: $0) },
                  payloadMimeType: payload?["mimeType"] as? String,
                  headerMimeType: headerMimeType,
                  contentCount: contents.count,
                  error: nil,
                  raw: "\(contents.map { $0.keys.sorted() })")
    }

    private init(fields: [String: String], payloadText: String?, payloadBlob: Data?,
                 payloadMimeType: String?, headerMimeType: String?, contentCount: Int,
                 error: [String: Any]?, raw: String) {
        self.fields = fields
        self.payloadText = payloadText
        self.payloadBlob = payloadBlob
        self.payloadMimeType = payloadMimeType
        self.headerMimeType = headerMimeType
        self.contentCount = contentCount
        self.error = error
        self.raw = raw
    }
}

/// `key: value`, or nothing at all. Only the keys the header grammar spells are
/// recognised, exactly as `dispatch_output`'s reader does it — so a worker's own
/// bytes appearing anywhere near this could not invent a field.
private func keyedHeader(_ line: String) -> (key: String, value: String)? {
    guard let colon = line.firstIndex(of: ":") else { return nil }
    let key = String(line[line.startIndex..<colon])
    guard headerKeys.contains(key) else { return nil }
    var value = String(line[line.index(after: colon)...])
    if value.hasPrefix(" ") { value.removeFirst() }
    return (key: key, value: value)
}

private let headerKeys: Set<String> = [
    "state", "reason", "generation", "source", "end", "errno", "suffix",
    "bytes-read", "bytes-retained", "bytes-evicted", "redactions", "served",
    "bytes-served", "bytes-withheld", "served-from", "whole", "content-encoding",
    "next",
]

// MARK: Asking

/// One `resources/read`, from one whole cowork process.
///
/// A process per read on purpose, exactly as `outputPage` does it: an address is
/// claimed to be a value a caller can keep rather than a handle into one
/// server's memory, and the only way to hold a build to that is to give each
/// read a server that has never seen the one before it.
func readResource(from environment: [String: String], uri: String) throws -> ResourceRead {
    let replies = try ask([.initialize, .initialized,
                           .request(id: 2, method: "resources/read", params: ["uri": uri])],
                          environment: environment)
    return ResourceRead(replies[2])
}

/// One `resources/list` page.
struct ResourceListing {
    let resources: [[String: Any]]
    let nextCursor: String?
    let error: [String: Any]?

    var uris: [String] { resources.compactMap { $0["uri"] as? String } }
    /// Every word cowork wrote into the listing, joined — what an absence
    /// assertion about somebody else's prose is made against.
    var prose: String {
        resources.flatMap { row in
            ["name", "title", "description", "mimeType", "uri"]
                .compactMap { row[$0] as? String }
        }.joined(separator: "\n")
    }

    var summary: String {
        "\(resources.count) resources, cursor \(nextCursor ?? "<none>")\n"
            + uris.prefix(6).joined(separator: "\n")
    }

    init(_ reply: [String: Any]?) {
        guard let reply else {
            resources = []; nextCursor = nil; error = nil
            return
        }
        guard let rows = reply["resources"] as? [[String: Any]] else {
            resources = []; nextCursor = nil; error = reply
            return
        }
        resources = rows
        nextCursor = reply["nextCursor"] as? String
        error = nil
    }
}

func listResources(from environment: [String: String],
                   after cursor: String? = nil) throws -> ResourceListing {
    var params: [String: Any] = [:]
    if let cursor { params["cursor"] = cursor }
    let replies = try ask([.initialize, .initialized,
                           .request(id: 2, method: "resources/list", params: params)],
                          environment: environment)
    return ResourceListing(replies[2])
}

/// The templates, which is how a caller learns the address grammar for
/// everything the listing did not carry.
func listResourceTemplates(from environment: [String: String]) throws -> [[String: Any]] {
    let replies = try ask([.initialize, .initialized,
                           .request(id: 2, method: "resources/templates/list", params: [:])],
                          environment: environment)
    return (replies[2]?["resourceTemplates"] as? [[String: Any]]) ?? []
}

/// What the handshake says this server can do about resources.
func declaredResourceCapability(from environment: [String: String]) throws -> [String: Any]? {
    let replies = try ask([.initialize], environment: environment)
    let capabilities = replies[1]?["capabilities"] as? [String: Any]
    return capabilities?["resources"] as? [String: Any]
}
