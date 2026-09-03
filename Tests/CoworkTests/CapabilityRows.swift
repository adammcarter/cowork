import Foundation

// What the `capabilities` journeys need in one place: how an answer is read.
//
// Shared rather than copied for the reason `ListedRows` gives — every helper
// here spells out a wire key, and two spellings would be two journeys able to
// disagree about what they read.

// MARK: The shape an answer is read in
//
// `capabilities` answers as text, in the `key: value` grammar `status` and
// `list` already render, so a caller reading one after another does not have to
// learn a third:
//
//     configuration-snapshot-revision: <opaque>
//
//     backend-display: ⟨FSI⟩claude⟨PDI⟩
//     transport: cli
//     configuration-admission: accepted
//     configured-executable-display: ⟨FSI⟩claude⟨PDI⟩
//     launch-path-display: ⟨FSI⟩/usr/local/bin/claude⟨PDI⟩
//     launch-preflight: candidate
//     launch-preflight-basis: filesystem_check
//     reachability: not_applicable
//     interactive: declared_unverified
//     resume: not_declared
//     session-driver-display: ⟨FSI⟩cowork-session-v1⟨PDI⟩
//
//     backend-display: ⟨FSI⟩grok⟨PDI⟩
//     transport: cli
//     configuration-admission: rejected
//     configuration-rejection-display: ⟨FSI⟩task_delivery = stdin_json_stream_user⟨PDI⟩
//     launch-preflight: not_performed(configuration_rejected)
//     reachability: not_applicable
//     interactive: not_declared
//     resume: not_declared
//
//     backend-display: ⟨FSI⟩omlx⟨PDI⟩
//     transport: endpoint
//     configuration-admission: accepted
//     endpoint-display: ⟨FSI⟩https://127.0.0.1:54321⟨PDI⟩
//     launch-preflight: not_applicable
//     reachability: reachable
//     reachability-http: 200
//     reachability-basis: live_probe
//     reachability-observed-at: 2026-08-11T01:23:45Z
//     interactive: not_declared
//     resume: not_declared
//
// Rows are separated by a blank line and start at `backend-display`. Every
// value that came out of somebody's configuration file travels under a
// `-display` key, rendered through the shipped `RenderedField` — escaped,
// bounded, wrapped in one renderer-owned FSI…PDI frame — exactly as a list row's
// task preview is. The remaining values are fixed vocabularies the renderer
// owns, which is what entitles them to travel bare.
//
// There is deliberately NO aggregate: no `available`, no `usable`, no
// `runnable`, no `recommended`, and no `context_dependent`. A caller reads two
// separate pieces of evidence and draws its own conclusion, because there is
// only evidence to read.

/// One capability row, as a caller reads it.
struct CapabilityRow {
    let fields: [String: String]

    subscript(_ key: String) -> String? { fields[key] }

    /// The CONTENT of a display field: the value of `<field>-display` with one
    /// renderer-owned FSI…PDI frame stripped when both halves are present.
    /// A journey whose claim IS the frame asserts on the raw field instead.
    func display(_ field: String) -> String? {
        guard let value = fields["\(field)-display"] else { return nil }
        var scalars = Array(value.unicodeScalars)
        guard scalars.count >= 2, scalars.first == "\u{2068}", scalars.last == "\u{2069}"
        else { return value }
        scalars.removeFirst()
        scalars.removeLast()
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }

    /// The backend this row is about, unframed.
    var backend: String { display("backend") ?? "" }
}

/// One whole answer: its rows, the snapshot they were read from, and the raw
/// text, so a failure can quote what actually came back rather than "nil".
struct CapabilityAnswer {
    let rows: [CapabilityRow]
    /// The response-level provenance line: which configuration snapshot both
    /// the admission facts and the frozen launch pathnames came from.
    let snapshotRevision: String?
    let isError: Bool
    let raw: String

    var backends: [String] { rows.map(\.backend) }

    func row(_ backend: String) -> CapabilityRow? { rows.first { $0.backend == backend } }

    init(_ reply: [String: Any]) {
        self.init(text: reply.text, isError: reply.isError)
    }

    init(text: String, isError: Bool) {
        raw = text
        self.isError = isError
        var rows: [CapabilityRow] = []
        var revision: String?
        var current: [String: String]?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            guard let field = capabilityField(String(line)) else { continue }
            switch field.key {
            case "configuration-snapshot-revision":
                revision = field.value
            case "backend-display":
                if let current { rows.append(CapabilityRow(fields: current)) }
                current = ["backend-display": field.value]
            default:
                current?[field.key] = field.value
            }
        }
        if let current { rows.append(CapabilityRow(fields: current)) }
        self.rows = rows
        snapshotRevision = revision
    }
}

/// `key: value`, or nothing at all. Only the keys a capability row is made of
/// are recognised, so a rendered path or reason that happens to contain a colon
/// cannot invent a field — the one place a foreign string could forge structure.
private func capabilityField(_ line: String) -> (key: String, value: String)? {
    guard let colon = line.firstIndex(of: ":") else { return nil }
    let key = String(line[line.startIndex..<colon])
    guard capabilityKeys.contains(key) else { return nil }
    var value = String(line[line.index(after: colon)...])
    if value.hasPrefix(" ") { value.removeFirst() }
    return (key: key, value: value)
}

/// Exactly the keys the grammar spells, matched exactly and case-sensitively.
private let capabilityKeys: Set<String> = [
    "configuration-snapshot-revision", "backend-id", "backend-display", "transport",
    "configuration-admission", "configuration-rejection-display",
    "configured-executable-display", "launch-path-display", "launch-path-truncated",
    "launch-preflight", "launch-preflight-basis", "reachability",
    "reachability-fault", "reachability-fault-value", "reachability-http",
    "reachability-basis", "reachability-observed-at", "endpoint-display",
    // The two conversation facts, and the driver a row selects. They are here
    // because the GRAMMAR grew, not because an assertion needed help: this set
    // is what the reader recognises at all, so a key missing from it is a line
    // the wire carries and no journey can see — indistinguishable from a build
    // that never emitted it. `interactive` and `resume` stay SEPARATE keys,
    // because one never implies the other.
    //
    // The driver travels under `-display` like every other value somebody wrote
    // in a configuration file: it is a free string and rows here are separated
    // by a blank line, so an unrendered one could forge a field or a whole row.
    "interactive", "resume", "session-driver-display",
]

/// Shape-only validation for a live observation's provenance. No journey
/// compares the value to its own clock; it proves only that the wire carries a
/// parseable UTC instant.
func isUTCReachabilityInstant(_ value: String?) -> Bool {
    guard let value, value.hasSuffix("Z") else { return false }
    let formatter = ISO8601DateFormatter()
    if formatter.date(from: value) != nil { return true }
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.date(from: value) != nil
}

/// The wire key for a live observation's instant, spelled once.
let observedAtKey = "reachability-observed-at"

/// One published answer with the observation INSTANT folded to a fixed word,
/// and every other byte left exactly as it arrived.
///
/// For the journeys that compare two whole renderings for equality.
/// `reachability-observed-at` records WHEN cowork looked, not what it saw: two
/// publications of one configuration are a few hundred milliseconds apart, and
/// they cross a second boundary whenever the machine is busy. Measured on this
/// worktree, the two renderings differed at `...T03:45:53Z` against
/// `...T03:45:52Z` and at no other byte.
///
/// So a raw comparison asserts two claims at once — that one credential
/// publishes one identity, and that two clock readings agree — and only the
/// first is true. The second is what made the journey report a change that did
/// not happen, which is the very fault the journey exists to catch.
///
/// ONLY the value, and ONLY on that key. The line keeps its position and its
/// spelling, so a build that dropped the field, renamed it, reordered the rows,
/// or folded which source answered into any other byte still fails the
/// comparison this was written to protect.
func withObservationInstantFolded(_ published: String) -> String {
    published.split(separator: "\n", omittingEmptySubsequences: false).map { line in
        line.hasPrefix("\(observedAtKey):") ? "\(observedAtKey): <observed>" : String(line)
    }.joined(separator: "\n")
}

// MARK: Asking

/// One whole answer, from one whole cowork process.
///
/// A process per call on purpose: a capability row is a statement about the
/// snapshot the server is HOLDING, and the only way to hold a build to that is
/// to give each snapshot a server that has never seen another.
func capabilityAnswer(from environment: [String: String],
                      backend: String? = nil) throws -> CapabilityAnswer {
    var arguments: [String: Any] = [:]
    if let backend { arguments["backend"] = backend }
    let replies = try ask([.initialize, .initialized,
                           .call(id: 2, "backend_list", arguments)],
                          environment: environment)
    guard let reply = replies[2] else {
        return CapabilityAnswer(text: "", isError: true)
    }
    return CapabilityAnswer(reply)
}

// MARK: The words that must not appear

/// Whether `text` uses `word` as a WORD — so `unavailable` does not count as
/// `available`, and `unrunnable` does not count as `runnable`.
///
/// Written out rather than taken from a regular expression, because the claim
/// is about a fixed vocabulary and a journey that could be fooled by a prefix
/// would be a journey that passed while the forbidden word shipped.
func usesTheWord(_ word: String, in text: String) -> Bool {
    let scalars = Array(text.unicodeScalars)
    let needle = Array(word.unicodeScalars)
    guard !needle.isEmpty, scalars.count >= needle.count else { return false }
    func isWordScalar(_ scalar: Unicode.Scalar) -> Bool {
        CharacterSet.alphanumerics.contains(scalar) || scalar == "_"
    }
    for start in 0...(scalars.count - needle.count) {
        guard Array(scalars[start..<(start + needle.count)]) == needle else { continue }
        let before = start > 0 ? scalars[start - 1] : " "
        let afterIndex = start + needle.count
        let after = afterIndex < scalars.count ? scalars[afterIndex] : " "
        if !isWordScalar(before), !isWordScalar(after) { return true }
    }
    return false
}

/// The vocabulary the design DELETED. A caller must not be able to read a
/// verdict where there is only evidence, and a word that never fires is a word
/// nothing tests — so neither may appear on the wire at all.
let vocabularyThatMustNotExist = [
    "runnable", "available", "usable", "recommended", "context_dependent", "ready",
]
