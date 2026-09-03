import Foundation

// What the `list` journeys need in one place: how a page is read, and how a
// record gets onto disk without a worker having produced it.
//
// Shared rather than copied for the reason `StoreOnDisk` gives — every helper
// here spells out a format or a path, and two spellings would be two journeys
// able to disagree about what they read.

// MARK: The shape a page is read in
//
// `list` answers as text, like every other tool here: `status` renders
// `key: value` lines and this follows it, because a caller reading one after
// the other should not have to learn two grammars.
//
//     id: d_0000...
//     backend-display: ⟨FSI⟩list_journey⟨PDI⟩
//     state: succeeded
//     generation: 3
//     verdict: succeeded (exit_code_only)
//     containment: unchecked
//     settlement: complete
//     persistence: committed
//     task-display: ⟨FSI⟩LIST JOURNEY: a planted record⟨PDI⟩
//     task-bytes: 31
//     task-truncated: false
//     workspace-display: ⟨FSI⟩none applied⟨PDI⟩
//     workspace-truncated: false
//
//     id: d_0001...
//     error: undecodable
//     detail: <bounded>
//
//     cursor: <token>
//
// Rows are separated by a blank line. A `cursor` line appears once, at the end,
// and ONLY when there is more to come — its absence is how a traversal ends.
// A row cowork could not read carries `error` (a fixed code: `unreadable`,
// `undecodable` or `initialising`) and a bounded `detail`, never a raw
// `localizedDescription`.
//
// The 2026-08-05 list-escaping design (v5) makes every transformed caller value
// structurally display-only: the wire keys are `task-display:`,
// `workspace-display:` and `backend-display:`, the old `task:`, `workspace:`
// and `backend:` keys are REMOVED and never aliased, and each display value is
// wrapped in one renderer-owned FSI (U+2068) … PDI (U+2069) frame with every
// hostile scalar inside rendered as a visible `\u{HEX}` escape (backslash as
// `\\`). `task-bytes`, `task-truncated` and `workspace-truncated` keep their
// names and their RAW-value meanings.
//
// A display field is therefore one line BY CONTRACT, not by fixture luck:
// newlines are in the escape profile now, so nothing a caller wrote can put a
// line break inside a rendered field.

/// The trusted bidi frame the renderer owns: FIRST STRONG ISOLATE before every
/// untrusted display value, POP DIRECTIONAL ISOLATE after it. Spelled once, so
/// a journey asserting on the frame and a journey stripping it cannot disagree
/// about which characters the frame is.
let firstStrongIsolate = "\u{2068}"
let popDirectionalIsolate = "\u{2069}"

/// One row of a listing, as a caller reads it.
struct ListedRow {
    let id: String
    let fields: [String: String]

    subscript(_ key: String) -> String? { fields[key] }

    /// The CONTENT of a display field: the value of `<field>-display` with one
    /// renderer-owned FSI…PDI frame stripped when both halves are present.
    ///
    /// Lenient about an absent frame on purpose — renderer-owned words like
    /// `none applied` are trusted text and the design does not require framing
    /// them — so an assertion about the words is about the words. A journey
    /// whose claim IS the frame asserts on the raw field instead.
    ///
    /// Stripped over SCALARS, not Characters: a frame beside a combining mark
    /// is still a frame, and a grapheme-based drop would eat the mark with it.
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
}

/// The canonical escape token for one scalar, computed independently of the
/// build: `\\` for a backslash, otherwise `\u{HEX}` — uppercase, no leading
/// zeroes. What a journey EXPECTS, so a build emitting any other spelling
/// fails against this rather than against itself.
func canonicalEscape(_ scalar: Unicode.Scalar) -> String {
    scalar == "\\" ? #"\\"# : #"\u{"# + String(scalar.value, radix: 16, uppercase: true) + "}"
}

/// Equality over BYTES, because Swift's `==` on strings is canonical
/// equivalence: a renderer that quietly normalised a caller's text would pass
/// `==` and fail the promise, which is `byte-identical`.
func byteIdentical(_ a: String?, _ b: String) -> Bool {
    guard let a else { return false }
    return Array(a.utf8) == Array(b.utf8)
}

/// One page: its rows, its continuation if there is one, the progress it
/// claims, and the raw text, so a failure can quote what actually came back
/// rather than "nil".
struct ListedPage {
    let rows: [ListedRow]
    let cursor: String?
    /// The 2026-08-05 filtering design's `advanced-this-page` line: how many
    /// candidates the cursor actually CROSSED on this page. `nil` when the
    /// page does not carry the line — which is the contract for an unfiltered
    /// page, and a defect for a filtered one.
    let advanced: Int?
    /// The three lines a filtered page states about its own search, so that a
    /// page of zero rows can never be read as "nothing matches anywhere":
    /// `matched` counts the confirmed matches ON THIS PAGE, `examined` the
    /// candidates this call decoded or began evaluating, and `more-remain`
    /// whether ground is left. `nil` on an unfiltered page, exactly as
    /// `advanced` is.
    let matched: Int?
    let examined: Int?
    let moreRemain: Bool?
    let isError: Bool
    let raw: String

    var identifiers: [String] { rows.map(\.id) }

    func row(_ id: String) -> ListedRow? { rows.first { $0.id == id } }

    init(_ reply: [String: Any]) {
        self.init(text: reply.text, isError: reply.isError)
    }

    init(text: String, isError: Bool) {
        raw = text
        self.isError = isError
        var rows: [ListedRow] = []
        var cursor: String?
        var advanced: Int?
        var matched: Int?
        var examined: Int?
        var moreRemain: Bool?
        var current: (id: String, fields: [String: String])?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            guard let field = keyed(String(line)) else { continue }
            let (key, value) = (field.key, field.value)
            switch key {
            case "cursor":
                cursor = value
            case "advanced-this-page":
                advanced = Int(value)
            case "matched":
                matched = Int(value)
            case "examined":
                examined = Int(value)
            case "more-remain":
                moreRemain = value == "true" ? true : (value == "false" ? false : nil)
            case "id":
                if let current { rows.append(ListedRow(id: current.id, fields: current.fields)) }
                current = (value, [:])
            default:
                current?.fields[key] = value
            }
        }
        if let current { rows.append(ListedRow(id: current.id, fields: current.fields)) }
        self.rows = rows
        self.cursor = cursor
        self.advanced = advanced
        self.matched = matched
        self.examined = examined
        self.moreRemain = moreRemain
    }
}

/// `key: value`, or nothing at all. Only the keys a row is made of are
/// recognised, so a preview that happens to contain a colon cannot invent a
/// field — the one place a foreign string could forge structure.
private func keyed(_ line: String) -> (key: String, value: String)? {
    guard let colon = line.firstIndex(of: ":") else { return nil }
    let key = String(line[line.startIndex..<colon])
    guard rowKeys.contains(key) else { return nil }
    var value = String(line[line.index(after: colon)...])
    if value.hasPrefix(" ") { value.removeFirst() }
    return (key: key, value: value)
}

/// Exactly the keys the v5 grammar spells, matched exactly and case-
/// sensitively. The old `task`, `workspace` and `backend` keys are NOT here:
/// they are removed from the wire, not aliased, and a parser that quietly kept
/// accepting them would be the compatibility path the design forbids.
///
/// The last six are the filtering design's additions:
/// `filter-membership` and `filter-unknown-fields` on a row whose membership
/// cowork could not establish, and `advanced-this-page`, `matched`, `examined`
/// and `more-remain` once per filtered page — the progress count and the three
/// lines that say what the search actually did.
private let rowKeys: Set<String> = [
    "id", "backend-display", "state", "generation", "verdict", "containment",
    "settlement", "persistence", "intent-display", "task-display", "task-bytes",
    "task-truncated",
    "workspace-display", "workspace-truncated", "error", "detail", "cursor",
    "filter-membership", "filter-unknown-fields", "advanced-this-page",
    "matched", "examined", "more-remain",
]

// MARK: Asking for a page

/// One page, from one whole cowork process.
///
/// A process per page on purpose: the cursor is claimed to be a value rather
/// than a memory address, and the only way to hold a build to that is to give
/// each page a server that has never seen the one before it.
///
/// `scope` is sent on every call because the tool requires it, and it defaults
/// to `global` here because the whole records root is what every journey using
/// this helper was written about. A helper's default is not the tool's: `list`
/// has none, and `AListingMustSayWhichScopeJourney` spells its own calls by
/// hand so that claim can be tested at all.
func listedPage(from environment: [String: String], after cursor: String? = nil,
                maxRows: Int? = nil, scope: String = "global") throws -> ListedPage {
    var arguments: [String: Any] = ["scope": scope]
    if let cursor { arguments["cursor"] = cursor }
    if let maxRows { arguments["max_rows"] = maxRows }
    let replies = try ask([.initialize, .initialized, .call(id: 2, "dispatch_list", arguments)],
                          environment: environment)
    guard let reply = replies[2] else {
        return ListedPage(text: "", isError: true)
    }
    return ListedPage(reply)
}

/// Every page of one traversal, each from its own process.
///
/// Capped, because a cursor that fails to advance is one of the four moves
/// round 4 ruled out and a suite that hung on it would report a timeout instead
/// of the defect. A traversal that reaches the cap has stalled, and the test
/// says so by checking the count.
func everyListedPage(from environment: [String: String], maxRows: Int? = nil,
                     scope: String = "global", upTo cap: Int = 40) throws -> [ListedPage] {
    var pages: [ListedPage] = []
    var cursor: String?
    repeat {
        let page = try listedPage(from: environment, after: cursor, maxRows: maxRows,
                                  scope: scope)
        pages.append(page)
        cursor = page.cursor
    } while cursor != nil && pages.count < cap
    return pages
}

// MARK: Asking for a FILTERED page (the 2026-08-05 filtering design)

/// One filtered page, from one whole cowork process.
///
/// `filter` carries the five declared predicate arguments — `id`, `state`,
/// `backend`, `task`, `workspace` — spelled exactly as the caller would spell
/// them. A workspace of `NSNull()` travels as JSON null, which the contract
/// distinguishes from the key being absent: null means "only records with an
/// established absent workspace"; absence means no workspace restriction.
///
/// The required `scope` is supplied unless `filter` already carries one, so a
/// journey whose claim IS the scope can spell it and every other journey does
/// not have to.
func filteredListedPage(from environment: [String: String], filter: [String: Any],
                        after cursor: String? = nil, maxRows: Int? = nil,
                        scope: String = "global") throws -> ListedPage {
    var arguments = filter
    if arguments["scope"] == nil { arguments["scope"] = scope }
    if let cursor { arguments["cursor"] = cursor }
    if let maxRows { arguments["max_rows"] = maxRows }
    let replies = try ask([.initialize, .initialized, .call(id: 2, "dispatch_list", arguments)],
                          environment: environment)
    guard let reply = replies[2] else {
        return ListedPage(text: "", isError: true)
    }
    return ListedPage(reply)
}

/// Every page of one filtered traversal, each from its own process.
///
/// The cap is higher than the unfiltered helper's because a filtered traversal
/// legitimately returns empty pages while the examination budget walks
/// non-matching ground — but it is still a cap, because a filtered cursor that
/// stops advancing is the stall the design forbids, and a hang would report a
/// timeout instead of the defect. A traversal that stops on an error page
/// returns it, so the failure can quote what came back.
func everyFilteredListedPage(from environment: [String: String], filter: [String: Any],
                             maxRows: Int? = nil, scope: String = "global",
                             upTo cap: Int = 80) throws -> [ListedPage] {
    var pages: [ListedPage] = []
    var cursor: String?
    repeat {
        let page = try filteredListedPage(from: environment, filter: filter,
                                          after: cursor, maxRows: maxRows, scope: scope)
        pages.append(page)
        if page.isError { return pages }
        cursor = page.cursor
    } while cursor != nil && pages.count < cap
    return pages
}

/// The rest of one traversal, resumed from a cursor a journey has kept while it
/// changed the store underneath it.
func remainingListedPages(from environment: [String: String], after cursor: String,
                          maxRows: Int? = nil, scope: String = "global",
                          upTo cap: Int = 40) throws -> [ListedPage] {
    var pages: [ListedPage] = []
    var next: String? = cursor
    while let cursor = next, pages.count < cap {
        let page = try listedPage(from: environment, after: cursor, maxRows: maxRows,
                                  scope: scope)
        pages.append(page)
        next = page.cursor
    }
    return pages
}

/// Every identifier a whole traversal returned, in the order it returned them —
/// duplicates kept, because returning one row twice is its own defect.
func everyListedIdentifier(_ pages: [ListedPage]) -> [String] {
    pages.flatMap(\.identifiers)
}

// MARK: Putting a record on disk without a worker

/// A record as a journey plants it.
///
/// Planting rather than dispatching, for the payloads a dispatch cannot carry:
/// a task larger than `ARG_MAX`, a backend name longer than configuration will
/// load, a path at the platform limit, and damage that no worker produces on
/// demand. The claim under test in those cases is what a READER does with what
/// is on disk, and the store is a documented read surface.
///
/// Anything a real dispatch CAN produce is produced by a real dispatch instead.
struct PlantedRecord {
    var id: String
    var backend = "list_journey_planted"
    var task = "LIST JOURNEY: a planted record"
    /// Worker tags are ordinary durable metadata: planted journeys need to be
    /// able to exercise the reader without starting a real worker.
    var tags: [String]?
    var workspacePath: String?
    var state = "succeeded"
    var verdictState: String? = "succeeded"
    var verdictStrength: String? = "exit_code_only"
    var verdictDiagnostics: [String]?
    /// The cause a `timed_out` or `cancelled` record must carry, because each
    /// of those two words does two jobs and a bare one is two facts wearing
    /// one. Absent by default, and that is right for every other state:
    /// demanding a cause from `succeeded` would be the same damage facing the
    /// other way, and the store refuses that too.
    var timeoutLimit: String?
    var timeoutPhase: String?
    var cancellationCause: String?
    var generation = 3
    var containment = "unchecked"
    var sawEOF = "unknown"
    var settlement = "complete"
    /// Left unwritten by default. A record nobody owns is one the startup sweep
    /// steps over, so a planted fixture cannot be reconciled out from under the
    /// journey that planted it.
    var owner: String?
    /// Whether a commitment marker vouches for this generation. Without one a
    /// reader reports the install as unproven, which is a real answer and one
    /// row below asks for on purpose.
    var proven = true
}

/// An identifier with a chosen place in the lexical order.
///
/// `d_` and a UUID-shaped body, so it is the 38 bytes the row is bounded to and
/// sorts exactly by `rank`. Position in the order is the whole point of the
/// bounds fixtures — an oversized row has to be provable first, in the middle
/// and last.
///
/// It cannot tell one ORDER from another, and nothing that uses it should
/// pretend otherwise: zero-padded hexadecimal of a fixed width sorts the same
/// way by bytes, by value and by any locale's rules, so a fixture built from
/// ranks alone is green for anything monotonic. `plantedIdentifier(body:)` is
/// what discriminates.
func plantedIdentifier(_ rank: Int) -> String {
    String(format: "d_%08x-0000-4000-8000-000000000000", rank)
}

/// The same shape with the first UUID group written out by hand.
///
/// For the orders only the BYTES can tell apart. `B` is `0x42` and `a` is
/// `0x61`, so a byte order puts `B` first while every case-insensitive,
/// localized or numeric order puts `a` first — and a root really does hold
/// both, because cowork mints its own identifiers from `UUID().uuidString`,
/// which is uppercase, while every fixture here is lower.
func plantedIdentifier(body: String) -> String {
    "d_\(body)-0000-4000-8000-000000000000"
}

/// Write a record where the store would have written it, and the marker that
/// vouches for it.
@discardableResult
func plant(_ record: PlantedRecord, under records: URL) throws -> String {
    var stored: [String: Any] = [
        "version": 3,
        "id": record.id,
        "backend": record.backend,
        "task": record.task,
        "state": record.state,
        "generation": record.generation,
        "containment": record.containment,
        "sawEOF": record.sawEOF,
        "settlement": record.settlement,
    ]
    if let path = record.workspacePath {
        stored["workspacePath"] = path
        // The store keeps the identity beside the path, and a path without one
        // is rebuilt as no workspace at all — which would quietly remove the
        // very field a path fixture exists to exercise.
        stored["workspaceDevice"] = 1
        stored["workspaceInode"] = 2
    }
    if let tags = record.tags { stored["tags"] = tags }
    if let verdictState = record.verdictState { stored["verdictState"] = verdictState }
    if let strength = record.verdictStrength { stored["verdictStrength"] = strength }
    if let diagnostics = record.verdictDiagnostics { stored["verdictDiagnostics"] = diagnostics }
    if let limit = record.timeoutLimit { stored["timeoutLimit"] = limit }
    if let phase = record.timeoutPhase { stored["timeoutPhase"] = phase }
    if let cause = record.cancellationCause { stored["cancellationCause"] = cause }
    if let owner = record.owner { stored["owner"] = owner }

    try reserve(record.id, under: records)
    let encoded = try JSONSerialization.data(withJSONObject: stored)
    guard FileManager.default.createFile(
        atPath: recordFile(of: record.id, under: records).path, contents: encoded,
        attributes: [.posixPermissions: 0o600]) else {
        throw PlantingFault.couldNotWrite(record.id)
    }
    if record.proven { try vouch(for: record.id, at: record.generation, under: records) }
    return record.id
}

/// A dispatch directory and nothing in it — the state ADR 021 clause 3 leaves
/// behind between reserving an identifier and installing its record.
func reserve(_ id: String, under records: URL) throws {
    try FileManager.default.createDirectory(
        at: records.appendingPathComponent(id), withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
}

/// A record whose bytes decode into nothing a reader can rebuild, with an
/// underlying error as large as `size` — an invalid state value is what carries
/// it, because a decoder quotes the value it could not use.
func plantUndecodable(_ id: String, under records: URL, errorBytes size: Int) throws {
    try reserve(id, under: records)
    let enormous = String(repeating: "X", count: size)
    let stored: [String: Any] = [
        "version": 3, "id": id, "backend": "list_journey_planted",
        "task": "LIST JOURNEY: a record nothing can rebuild",
        "state": enormous, "generation": 1,
        "containment": "unchecked", "sawEOF": "unknown", "settlement": "complete",
    ]
    let encoded = try JSONSerialization.data(withJSONObject: stored)
    guard FileManager.default.createFile(
        atPath: recordFile(of: id, under: records).path, contents: encoded,
        attributes: [.posixPermissions: 0o600]) else {
        throw PlantingFault.couldNotWrite(id)
    }
}

/// A record present, `0600` to nobody: the case the `unreadable` code exists
/// for, and the one no journey had a fixture for.
///
/// Planted whole and then closed, so what fails is the OPEN and not the decode
/// — a reader that reports this as `undecodable` has told a caller to look for
/// a damaged record when what it has is a permission it can fix.
func plantUnreadable(_ id: String, under records: URL) throws {
    try plant(PlantedRecord(id: id, task: "LIST JOURNEY: a record nothing may open"),
              under: records)
    try FileManager.default.setAttributes([.posixPermissions: 0o000],
                                          ofItemAtPath: recordFile(of: id, under: records).path)
}

/// A record that is valid JSON from end to end and far too large to project.
///
/// The other half of the pre-decode limit: a record UNDER it with a huge task
/// is an ordinary row that says it was truncated, and one OVER it is
/// `unreadable` with a detail saying why. Nothing about this file is malformed,
/// so a reader that answers `undecodable` is describing damage that is not
/// there.
///
/// Written in chunks rather than assembled in memory, so the fixture costs a
/// file rather than a resident copy of itself.
func plantEnormousRecord(_ id: String, under records: URL, taskBytes: Int) throws {
    try reserve(id, under: records)
    let file = recordFile(of: id, under: records)
    guard FileManager.default.createFile(atPath: file.path, contents: Data(),
                                         attributes: [.posixPermissions: 0o600]) else {
        throw PlantingFault.couldNotWrite(id)
    }
    let handle = try FileHandle(forWritingTo: file)
    defer { try? handle.close() }
    let head = "{\"version\":3,\"id\":\"\(id)\",\"backend\":\"list_journey_planted\","
        + "\"state\":\"succeeded\",\"verdictState\":\"succeeded\","
        + "\"verdictStrength\":\"exit_code_only\",\"generation\":1,"
        + "\"containment\":\"unchecked\",\"sawEOF\":\"unknown\","
        + "\"settlement\":\"complete\",\"task\":\""
    try handle.write(contentsOf: Data(head.utf8))
    let chunk = Data(String(repeating: "H", count: 1024 * 1024).utf8)
    var written = 0
    while written < taskBytes {
        let room = min(chunk.count, taskBytes - written)
        try handle.write(contentsOf: chunk.prefix(room))
        written += room
    }
    try handle.write(contentsOf: Data("\"}".utf8))
}

// MARK: Names in the root that are not dispatches at all

/// The longest single path component this filesystem will accept.
///
/// `NAME_MAX` is 255 bytes, so the four-kilobyte directory name this fixture
/// stands in for cannot be created on the machine at all — and 255 is still
/// nearly seven times the 38 bytes the row table declares `id` to be, which is
/// the whole of the defect: the one field said to be fixed carrying whatever a
/// directory happens to be called.
let longestNameThisFilesystemAllows = String(repeating: "z", count: 255)

/// A directory in the records root that no cowork could have minted.
func plantStrayDirectory(named name: String, under records: URL) throws {
    try FileManager.default.createDirectory(
        at: records.appendingPathComponent(name), withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
}

/// A plain file sitting where dispatch directories live.
func plantStrayFile(named name: String, under records: URL) throws {
    try FileManager.default.createDirectory(at: records, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
    guard FileManager.default.createFile(
        atPath: records.appendingPathComponent(name).path,
        contents: Data("LIST JOURNEY: not a dispatch".utf8),
        attributes: [.posixPermissions: 0o600]) else {
        throw PlantingFault.couldNotWrite(name)
    }
}

/// Take a planted or recorded dispatch away, the way another process removing
/// it would.
func uproot(_ id: String, under records: URL) throws {
    try FileManager.default.removeItem(at: records.appendingPathComponent(id))
}

/// Leave the proof that a generation reached the device.
///
/// Its name carries the identifier and the generation and its content is
/// nothing, exactly as the store writes it. A planted record without one reads
/// as installed-but-unproven, which is a different answer and not the one most
/// of these fixtures are about.
private func vouch(for id: String, at generation: Int, under records: URL) throws {
    let directory = records.appendingPathComponent(".committed")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
    guard FileManager.default.createFile(
        atPath: directory.appendingPathComponent("\(id).\(generation)").path, contents: Data(),
        attributes: [.posixPermissions: 0o600]) else {
        throw PlantingFault.couldNotWrite(id)
    }
}

enum PlantingFault: Error, CustomStringConvertible {
    case couldNotWrite(String)

    var description: String {
        switch self {
        case let .couldNotWrite(id): "a journey could not plant \(id)"
        }
    }
}

// MARK: The canary

/// A path nothing cowork runs may ever create.
///
/// Every journey below hands a worker a conspicuous, inert task. This is what
/// says so: it is checked before the workers run and again after, so a fixture
/// that quietly became a command is caught by the suite rather than by the
/// machine it ran on.
let canaryPath = "/tmp/cowork-must-not-exist"

var canaryIsAbsent: Bool { !FileManager.default.fileExists(atPath: canaryPath) }
