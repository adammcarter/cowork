import Foundation

// What the `output` journeys need in one place: the grammar a sealed page is
// read in, and how one page is asked for.
//
// Shared rather than copied for the reason `ListedRows` gives — every helper
// here spells out a key or a path, and two spellings would be two journeys able
// to disagree about what they read.

// MARK: The shape a page is read in
//
// `output` answers as text, like every other tool here: `status` renders
// `key: value` lines and `list` follows it, so this does too. A caller reading
// one after another should not have to learn three grammars.
//
//     state: available
//     generation: g_2F1C...
//     source: stdout
//     end: eof
//     suffix: complete
//     bytes-read: 52428800
//     bytes-retained: 2097152
//     bytes-evicted: 50331648
//     content-encoding: base64
//     content: VEhFLUNPTkNMVVNJT04...
//     cursor: <token>
//
// `state` is the first line of every answer and is one of exactly six words:
//
//     available            a sealed generation exists and this page is from it
//     not_ready            the worker is not terminal, or capture has not settled
//     unavailable          there is no readable generation, and `reason` says why
//     purged               there was one, and it was deliberately removed
//     capture_disabled     retention was never armed, and `reason` says why
//     legacy_not_captured  written by a build that captured nothing
//
// `end` is the per-source capture ending — `eof`, `read_fault`, `forced_cutoff`
// or `owner_lost` — and `suffix` is `complete` only after `eof`. `bytes-read`
// and `bytes-evicted` carry `unknown` where the count did not survive, never a
// zero standing in for one.
//
// A `cursor` line appears once, at the end, and ONLY when more remains; its
// absence is how a traversal ends. Paging is TAIL-FIRST: the first page is the
// end of the channel, because the end of an answer is the useful end.
//
// The bytes travel base64 under an explicit `content-encoding`, because JSON
// cannot carry arbitrary bytes as a string and a per-page decode would emit
// replacement characters wherever a scalar spans two pages. A caller that asks
// for `view: text` gets a clearly-marked lossy rendering after a `--- text ---`
// fence instead, exactly as `status` fences its transcripts.

/// One page of one channel, as a caller reads it.
struct OutputPage {
    let fields: [String: String]
    /// Everything after the `--- text ---` fence, when a text view was asked
    /// for. `nil` when the page carries bytes instead.
    let text: String?
    let isError: Bool
    /// Kept so a failure can quote what actually came back rather than "nil".
    let raw: String

    subscript(_ key: String) -> String? { fields[key] }

    var state: String? { fields["state"] }
    var reason: String? { fields["reason"] }
    var generation: String? { fields["generation"] }
    var source: String? { fields["source"] }
    var end: String? { fields["end"] }
    var suffix: String? { fields["suffix"] }
    var cursor: String? { fields["cursor"] }
    var contentEncoding: String? { fields["content-encoding"] }

    var bytesRead: String? { fields["bytes-read"] }
    var bytesRetained: String? { fields["bytes-retained"] }
    var bytesEvicted: String? { fields["bytes-evicted"] }

    /// The page WITHOUT its payload, bounded — every line as it came back, with
    /// the base64 replaced by its length. What a failure message quotes, because
    /// a page can be megabytes of content and none of it says anything about
    /// why the assertion failed.
    var summary: String {
        let lines = raw.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            line.hasPrefix("content: ") ? "content: <\(line.count - 9) chars>" : String(line)
        }
        return String(lines.joined(separator: "\n").prefix(600))
    }

    /// The page's payload, decoded. `nil` when there was no `content` line or
    /// it was not the base64 the encoding claims — which is itself a defect a
    /// journey can assert on, rather than something to paper over.
    var bytes: Data? {
        guard let content = fields["content"] else { return nil }
        return Data(base64Encoded: content)
    }

    init(_ reply: [String: Any]) {
        self.init(text: reply.text, isError: reply.isError)
    }

    init(text answer: String, isError: Bool) {
        raw = answer
        self.isError = isError
        var fields: [String: String] = [:]
        var view: String?
        if let fence = answer.range(of: "--- text ---\n") {
            view = String(answer[fence.upperBound...])
        }
        let header = answer.range(of: "--- text ---\n").map { String(answer[..<$0.lowerBound]) }
            ?? answer
        for line in header.split(separator: "\n", omittingEmptySubsequences: false) {
            guard let field = keyedOutput(String(line)) else { continue }
            fields[field.key] = field.value
        }
        self.fields = fields
        text = view
    }
}

/// `key: value`, or nothing at all. Only the keys a page is made of are
/// recognised, so a base64 payload that happens to contain a colon cannot
/// invent a field — the one place a worker's own bytes could forge structure.
private func keyedOutput(_ line: String) -> (key: String, value: String)? {
    guard let colon = line.firstIndex(of: ":") else { return nil }
    let key = String(line[line.startIndex..<colon])
    guard outputKeys.contains(key) else { return nil }
    var value = String(line[line.index(after: colon)...])
    if value.hasPrefix(" ") { value.removeFirst() }
    return (key: key, value: value)
}

/// Exactly the keys the sealed-page grammar spells, matched exactly and
/// case-sensitively.
private let outputKeys: Set<String> = [
    "state", "reason", "generation", "source", "end", "errno", "suffix",
    "bytes-read", "bytes-retained", "bytes-evicted", "content-encoding",
    "content", "replaced", "cursor",
]

// MARK: Asking for a page

/// One page, from one whole cowork process.
///
/// A process per page on purpose, exactly as the `list` journeys do it: the
/// continuation is claimed to be a value rather than a memory address, and the
/// only way to hold a build to that is to give each page a server that has
/// never seen the one before it.
func outputPage(from environment: [String: String], id: String, source: String,
                after cursor: String? = nil, maxBytes: Int? = nil,
                view: String? = nil) throws -> OutputPage {
    var arguments: [String: Any] = ["id": id, "source": source]
    if let cursor { arguments["cursor"] = cursor }
    if let maxBytes { arguments["max_bytes"] = maxBytes }
    if let view { arguments["view"] = view }
    let replies = try ask([.initialize, .initialized, .call(id: 2, "dispatch_output", arguments)],
                          environment: environment)
    guard let reply = replies[2] else {
        return OutputPage(text: "", isError: true)
    }
    return OutputPage(reply)
}

/// Every page of one traversal of one channel, each from its own process.
///
/// Capped, because a continuation that fails to advance is the stall the design
/// forbids and a suite that hung on it would report a timeout instead of the
/// defect. A traversal that reaches the cap has stalled, and a test says so by
/// checking the count.
func everyOutputPage(from environment: [String: String], id: String, source: String,
                     maxBytes: Int? = nil, upTo cap: Int = 40) throws -> [OutputPage] {
    var pages: [OutputPage] = []
    var cursor: String?
    repeat {
        let page = try outputPage(from: environment, id: id, source: source,
                                  after: cursor, maxBytes: maxBytes)
        pages.append(page)
        if page.isError { return pages }
        cursor = page.cursor
    } while cursor != nil && pages.count < cap
    return pages
}

/// Every byte of one channel, in the order the worker wrote them.
///
/// Paging is tail-first, so the pages arrive from the end backwards and the
/// payload is assembled by prepending. A journey comparing against what a
/// worker wrote is comparing against the worker's order, not the reader's.
func everyOutputByte(from environment: [String: String], id: String, source: String,
                     maxBytes: Int? = nil) throws -> Data {
    var whole = Data()
    for page in try everyOutputPage(from: environment, id: id, source: source,
                                    maxBytes: maxBytes) {
        guard let bytes = page.bytes else { continue }
        whole = bytes + whole
    }
    return whole
}

// MARK: Payloads a journey can recognise on sight

/// Every byte value, written by a worker one octal escape at a time.
///
/// `printf` is the only thing in a POSIX shell that can emit a NUL, and it
/// takes the value as an octal escape — which is also why this is built here
/// rather than written as a literal: a control byte sitting in a Swift source
/// file is invisible in every diff it ever appears in.
let everyByteValueWorker = """
i=0
while [ $i -lt 256 ]; do
  printf "\\\\$(printf '%03o' $i)"
  i=$((i+1))
done
"""

/// What that worker wrote, as this suite expects to read it back.
var everyByteValue: Data { Data((0...255).map { UInt8($0) }) }
