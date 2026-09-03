import Foundation

// What the `catalogue` journeys need in one place: how an answer is read, how a
// station naming providers is written, and what an OpenAI-compatible models
// listing looks like on the wire.
//
// Shared rather than copied for the reason `ListedRows` and `CapabilityRows`
// both give — every helper here spells out a wire key or a body shape, and two
// spellings would be two journeys able to disagree about what they read.

// MARK: The shape an answer is read in
//
// `catalogue` answers as text, in the `key: value` grammar `status`, `list` and
// `capabilities` already render, so a caller reading one after another does not
// have to learn a fourth (the 2026-08-09 catalogue design):
//
//     backend-id: nvidia
//     listing: catalogue
//     model-count: 2
//     model-id: 01-ai/yi-large
//     model-id: adept/fuyu-8b
//
//     backend-id: omlx
//     listing: unavailable
//     listing-fault: credential_missing
//
//     backend-id: claude
//     listing: not_queried
//
// Rows are separated by a blank line and start at `backend-id`. `listing` is one
// of three words — `catalogue`, `unavailable`, `not_queried` — and a row that is
// `unavailable` carries a `listing-fault` from cowork's OWN closed vocabulary,
// never a response body, header or URL.
//
// `model-id` is the one repeated key, which is why the reader keeps a list of
// them beside the single-valued fields: a row's ids are what the caller feeds
// straight back into `dispatch`, and `model-count` is a claim ABOUT that list.

/// One catalogue row, as a caller reads it.
struct CatalogueRow {
    /// The single-valued fields. A repeated one keeps the last, which is enough
    /// for everything asked here — `model-id` is read from `modelIDs` instead.
    let fields: [String: String]
    /// Every `model-id` this row rendered, in the order it rendered them.
    /// Duplicates are KEPT: a provider listing one id twice is what the endpoint
    /// said, and filtering it would be cowork editing the answer.
    let modelIDs: [String]
    /// Every `model-effort` this row rendered, in order. Repeated like
    /// `model-id` and read the same way — an effort is a value a caller pastes
    /// back into `dispatch`, so it is exact bytes on a line of its own.
    let efforts: [String]
    /// Every `printed-line`, in the order the PROGRAM printed them. Kept apart
    /// from `modelIDs` on purpose: this reader must not be able to mistake a
    /// program's own sentence for an identifier, because that is the whole
    /// distinction the answer draws.
    let printedLines: [String]
    /// This row's own lines, verbatim, so a claim about what a row does NOT
    /// carry can be made against the row rather than against the whole answer.
    let raw: String

    subscript(_ key: String) -> String? { fields[key] }

    /// The backend this row is about. Bare on the wire, because a backend name
    /// is a TOML table key and one carrying a control could never have been
    /// admitted to the snapshot.
    var backend: String { fields["backend-id"] ?? "" }

    /// `catalogue`, `unavailable` or `not_queried` — and nothing else is a state.
    var listing: String? { fields["listing"] }

    /// Cowork's own word for why it could not answer. `nil` on a row that did.
    ///
    /// The WORD alone, so a journey compares it against a closed vocabulary
    /// rather than parsing English. Whatever the word needs beside it — a
    /// status number, the reference a credential fault is about — is
    /// `faultValue`, on its own line, because a fault that sometimes carried a
    /// value and sometimes did not would be a word nobody could match on.
    var fault: String? { fields["listing-fault"] }

    /// What the fault is ABOUT: `503`, or `env:NVIDIA_API_KEY`. Never a secret,
    /// and never anything the endpoint wrote.
    var faultValue: String? { fields["listing-fault-value"] }

    /// What the row CLAIMS it listed, as a number rather than as text, so a
    /// journey comparing it against the ids it can see is comparing two counts.
    var modelCount: Int? { fields["model-count"].flatMap(Int.init) }

    /// What the row CLAIMS it transcribed. A DIFFERENT key from `model-count`,
    /// so a reader cannot be handed a number of sentences and told it is a
    /// number of models.
    var printedLineCount: Int? { fields["printed-line-count"].flatMap(Int.init) }

    /// Which model a bare dispatch to this backend runs, where the source said.
    var defaultModel: String? { fields["default-model-id"] }

    /// The effort this row runs at unasked, where the source said. Single-valued
    /// per model; a journey reading a multi-model row asks the raw lines.
    var defaultEffort: String? { fields["model-default-effort"] }
}

/// One whole answer: its rows and the raw text, so a failure can quote what
/// actually came back rather than "nil".
struct CatalogueAnswer {
    let rows: [CatalogueRow]
    let isError: Bool
    let raw: String

    var backends: [String] { rows.map(\.backend) }

    func row(_ backend: String) -> CatalogueRow? { rows.first { $0.backend == backend } }

    /// Every model id in the whole answer, across every row.
    var modelIDs: [String] { rows.flatMap(\.modelIDs) }

    init(_ reply: [String: Any]) {
        self.init(text: reply.text, isError: reply.isError)
    }

    init(text: String, isError: Bool) {
        raw = text
        self.isError = isError
        var rows: [CatalogueRow] = []
        var fields: [String: String] = [:]
        var ids: [String] = []
        var efforts: [String] = []
        var printed: [String] = []
        var lines: [String] = []
        func close() {
            guard !fields.isEmpty else { return }
            rows.append(CatalogueRow(fields: fields, modelIDs: ids, efforts: efforts,
                                     printedLines: printed,
                                     raw: lines.joined(separator: "\n")))
            fields = [:]
            ids = []
            efforts = []
            printed = []
            lines = []
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            guard let field = catalogueField(String(line)) else { continue }
            if field.key == "backend-id" { close() }
            lines.append(String(line))
            switch field.key {
            case "model-id": ids.append(field.value)
            case "model-effort": efforts.append(field.value)
            case "printed-line": printed.append(field.value)
            default: fields[field.key] = field.value
            }
        }
        close()
        self.rows = rows
    }
}

/// `key: value`, or nothing at all. Only the keys the catalogue grammar spells
/// are recognised, so a rendered fault or id that happens to contain a colon
/// cannot invent a field — the one place a foreign string could forge structure.
///
/// A REMOTE id that forges `backend-id:` at the start of a line IS recognised
/// here, and deliberately: that is the forgery the design has to prevent, and a
/// reader that could not see it could not fail on it.
private func catalogueField(_ line: String) -> (key: String, value: String)? {
    guard let colon = line.firstIndex(of: ":") else { return nil }
    let key = String(line[line.startIndex..<colon])
    guard catalogueKeys.contains(key) else { return nil }
    var value = String(line[line.index(after: colon)...])
    if value.hasPrefix(" ") { value.removeFirst() }
    return (key: key, value: value)
}

/// Exactly the keys the grammar spells, matched exactly and case-sensitively.
/// A key missing from this set is a line the wire carries and no journey can
/// see — indistinguishable from a build that never emitted it.
private let catalogueKeys: Set<String> = [
    "backend-id", "listing", "listing-fault", "listing-fault-value",
    "model-count", "model-id", "model-effort", "model-default-effort",
    "default-model-id", "printed-line-count", "printed-line",
]

/// The four words a `listing` may be, and nothing else is a state. Written out
/// so a journey asserting the vocabulary is closed has something to assert
/// against.
///
/// `transcribed` is the one that carries a judgement: the program answered and
/// COWORK DID NOT PARSE IT, so what is beneath the row is its own words under
/// `printed-line` and never an identifier under `model-id`.
let catalogueStates: Set<String> = ["catalogue", "unavailable", "not_queried", "transcribed"]

/// Why a listing did not happen, in COWORK'S OWN words.
///
/// A closed vocabulary and never a response body, header or URL: a hostile
/// endpoint sees the credential cowork sent it and can reflect it back, so
/// anything the endpoint wrote is a sink a secret may re-enter through.
///
/// Two of these were the design's own findings and are here because they must
/// stay APART from a neighbour that reads like them:
///
/// ```
///   credential_missing      the reference names nothing. "you never set this"
///   credential_unusable     a source cowork could not read. "it is on the
///                           machine and cowork could not use it"
///
///   malformed_body          the endpoint sent something that is not a listing
///   identifier_not_renderable  the body was fine. COWORK'S rendering policy
///                           refused an id, and saying `malformed_body` would
///                           blame the provider for cowork's own rule
/// ```
enum CatalogueFault {
    static let credentialMissing = "credential_missing"
    static let credentialUnusable = "credential_unusable"
    static let noModelsPath = "no_models_path"
    static let httpStatus = "http_status"
    static let malformedBody = "malformed_body"
    static let timeout = "timeout"
    static let transportFault = "transport_fault"
    static let incompleteListing = "incomplete_listing"
    static let identifierNotRenderable = "identifier_not_renderable"
    static let responseTooLarge = "response_too_large"
    /// Cowork could not START the program. Nothing ran.
    static let notStarted = "not_started"
    /// It ran and ended without succeeding, and the value is the ending.
    static let commandFailed = "command_failed"
    /// It ran, it did not fail, and the answer never came.
    static let noAnswer = "no_answer"
    static let hostNotFound = "host_not_found"
    static let connectionRefused = "connection_refused"
    static let connectionLost = "connection_lost"

    /// Every one of them, so a journey can assert that exactly one is stated.
    static let every = [credentialMissing, credentialUnusable, noModelsPath, httpStatus,
                        malformedBody, timeout, transportFault, incompleteListing,
                        identifierNotRenderable, hostNotFound, connectionRefused,
                        connectionLost, responseTooLarge, notStarted, commandFailed,
                        noAnswer]
}

// MARK: Asking

/// One whole answer, from one whole cowork process.
///
/// A process per call on purpose, for the reason `capabilityAnswer` gives: the
/// answer is a statement about the snapshot the server is HOLDING, and the only
/// way to hold a build to that is to give each snapshot a server that has never
/// seen another.
func catalogueAnswer(from environment: [String: String],
                     backend: String? = nil) throws -> CatalogueAnswer {
    var arguments: [String: Any] = [:]
    if let backend { arguments["backend"] = backend }
    return try catalogueAnswer(from: environment, arguments: arguments)
}

/// The same, with the arguments spelled out — for the rows that send a key the
/// tool does not declare.
func catalogueAnswer(from environment: [String: String],
                     arguments: [String: Any]) throws -> CatalogueAnswer {
    let replies = try ask([.initialize, .initialized,
                           .call(id: 2, "backend_models", arguments)],
                          environment: environment)
    guard let reply = replies[2] else {
        return CatalogueAnswer(text: "", isError: true)
    }
    return CatalogueAnswer(reply)
}

// MARK: The station a catalogue is read from

extension JourneyStage {
    /// A file naming one CLI row and whatever provider rows the journey wants.
    ///
    /// The CLI row is not decoration: `not_queried` is a claim about a CLI row,
    /// and a station holding only endpoints has nothing to make it about. It is
    /// called `claude` because that is the row the design's own example shows
    /// answering `not_queried` — and nothing anywhere infers anything from the
    /// name, which is the point of the invariant it is named after.
    func catalogueConfigured(_ providers: String) throws -> [String: String] {
        try configured("""
        [cli.claude]
        executable = "/bin/sh"
        args = ["-c", "printf 'a local worker ran'", "{task}"]
        task_delivery = "argv"

        \(providers)
        """)
    }

    /// One `[provider.*]` row, written as text so a journey can put anything at
    /// all in `base_url` — which is the point of two of the rows here.
    ///
    /// `kind` is REQUIRED on a provider row (ADR 008 clause 8), so it is a
    /// defaulted parameter rather than an optional one: every row written here
    /// names a dialect, and a journey that is ABOUT the dialect names its own.
    func providerRow(_ name: String, baseURL: String,
                     credential: String? = nil, kind: String = "openai_compatible",
                     chatPath: String? = nil) -> String {
        """
        [provider.\(name)]
        base_url = "\(baseURL)"
        kind = "\(kind)"
        \(chatPath.map { "chat_path = \"\($0)\"" } ?? "")
        \(credential.map { "credential = \"\($0)\"" } ?? "")

        """
    }

    /// The same row against a stub on this machine.
    func providerRow(_ name: String, port: Int,
                     credential: String? = nil, kind: String = "openai_compatible") -> String {
        providerRow(name, baseURL: "http://127.0.0.1:\(port)", credential: credential, kind: kind)
    }
}

// MARK: What a models listing looks like on the wire

/// The body every OpenAI-compatible server sends for `GET /v1/models`.
///
/// The ids are interpolated as raw JSON so a journey can plant an ESCAPE — the
/// whole point of the identifier rows is a body that is perfectly valid JSON
/// carrying a decoded id cowork must refuse to render.
func modelsBody(rawIDs: [String]) -> String {
    let members = rawIDs.map { "{\"id\":\"\($0)\",\"object\":\"model\",\"owned_by\":\"red\"}" }
    return "{\"object\":\"list\",\"data\":[\(members.joined(separator: ","))]}"
}

/// One whole 200 carrying that listing.
func modelsResponse(rawIDs: [String]) -> String {
    httpResponse(200, "OK", body: modelsBody(rawIDs: rawIDs))
}

/// A recognisable credential value: conspicuous enough to find anywhere on the
/// wire, and shaped like nothing a fault vocabulary would ever contain.
let catalogueSecret = "sk-catalogue-CREDENTIAL-VALUE-9f31"

/// The variable that carries it. No machine sets this and no fixture exports it
/// unless a journey says so.
let catalogueCredentialName = "COWORK_RED_CATALOGUE_TOKEN"
