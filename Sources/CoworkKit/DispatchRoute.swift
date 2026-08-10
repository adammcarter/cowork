/// WHICH KIND of backend a dispatch name resolved to, and which model ran —
/// decided once at dispatch and never derived from the stored name again.
///
/// v1 wrote the model refusals as rules about a dispatch STRING, and round 1
/// showed where that goes wrong: `[cli."zen/big-pickle"]` is a legal row name,
/// it wins on the exact-name path, and it carries NO dispatch-time model even
/// though the string it was named by contains a slash. An implementation
/// reading "contains a slash" as "a model was supplied" would inject
/// `big-pickle` into a row the user named whole.
///
/// ```
///   exactCLI                     the name matched a row, whole. never a model.
///   provider(name:model:)        [provider.*], as it has always been
///   modelCLI(row:model:)         a [cli.*] row that declares model_args
/// ```
///
/// It is kept on the RECORD as well, because re-splitting a stored name is
/// reconstruction and reconstruction can disagree with what actually ran:
///
/// ```
///   [cli."zen/big-pickle"]   exact row, wins outright, NO model
///   [cli.zen]                model-aware
///         │
///         └── dispatch zen/big-pickle  →  the EXACT row runs
///                 │
///                 └── the user deletes the exact row, and a follow-up that
///                     re-split the name would find [cli.zen] and continue
///                     against a different backend and a model nobody chose
/// ```
public enum DispatchRoute: Equatable, Sendable {
    /// The name matched a `[cli.*]` row whole. Never a model, whatever the
    /// name it matched happens to contain.
    case exactCLI
    /// `provider/model` against a `[provider.*]` row.
    case provider(name: String, model: String)
    /// `row/model` against a `[cli.*]` row that declares `model_args`.
    case modelCLI(row: String, model: String)
    /// These bytes predate routes being recorded. NOT a fourth kind of
    /// dispatch and never written by a resolution — it is what a record from
    /// before this slice says about itself, and it licenses re-derivation
    /// under the PRE-SLICE grammar rather than a guess at which route ran.
    case unrecorded

    /// The schema version from which a record CARRIES a route.
    ///
    /// The version is bumped in the same commit that adds the field, because a
    /// field added without moving the version is the precise mistake
    /// `TerminalCause.versionThatDemandsACause` is a monument to: a rule
    /// applied to bytes that predated it, with nothing able to tell an old
    /// record from a broken new one.
    ///
    /// **`version` gates the DEMAND and never the contradiction.** Below this
    /// an absent route is HISTORY; at or above it an absent route is DAMAGE,
    /// and damage is refused rather than quietly downgraded into "no model".
    public static let versionThatCarriesAModelRoute = 5

    /// The model this dispatch named, or `nil` for one that named none.
    ///
    /// A fact of its own rather than something a reader digs back out of the
    /// backend string — which is the whole reason this value exists.
    public var model: String? {
        switch self {
        case .exactCLI, .unrecorded: nil
        case let .provider(_, model): model
        case let .modelCLI(_, model): model
        }
    }

    /// The `[cli.*]` row that ran, for a route that names one apart from the
    /// dispatch name. `nil` for an exact row — whose name IS the row — and for
    /// an endpoint, which spawns nothing.
    public var row: String? {
        switch self {
        case let .modelCLI(row, _): row
        case .exactCLI, .provider, .unrecorded: nil
        }
    }

    // MARK: On disk

    /// The word a record carries. Flat and spelled out, so a person reading
    /// `record.json` can see which route ran without parsing anything.
    var storedWord: String {
        switch self {
        case .exactCLI: "exact_cli"
        case .provider: "provider"
        case .modelCLI: "model_cli"
        case .unrecorded: "unrecorded"
        }
    }

    /// The row or provider name a record carries beside the word, and the model
    /// beside that. Both absent for `exactCLI`, because its name is the
    /// record's own `backend` and a second copy could disagree with it.
    var storedRow: String? {
        switch self {
        case let .provider(name, _): name
        case let .modelCLI(row, _): row
        case .exactCLI, .unrecorded: nil
        }
    }

    var storedModel: String? { model }

    /// The route these stored fields describe, or `nil` for a combination no
    /// correct writer ever produced.
    ///
    /// Refused rather than repaired: a `model_cli` with no row is a record that
    /// cannot say what ran, and reading past that is how damage becomes a
    /// plausible lie.
    init?(storedWord word: String, row: String?, model: String?) {
        switch word {
        case "exact_cli":
            self = .exactCLI
        case "unrecorded":
            self = .unrecorded
        case "provider":
            guard let row, let model else { return nil }
            self = .provider(name: row, model: model)
        case "model_cli":
            guard let row, let model else { return nil }
            self = .modelCLI(row: row, model: model)
        default:
            return nil
        }
    }
}

/// What a dispatch NAME means against one configuration snapshot.
///
/// One function, because the two refusals this slice adds judge a SELECTED
/// ROUTE rather than a string — and a rule written twice is a rule that will
/// disagree with itself. `dispatch` asks it about a caller's name; `follow_up`
/// asks it about the row a record's route already named.
enum BackendResolution: Sendable {
    /// The name matched a row WHOLE. Never a model, whatever it contains.
    case exactCLI(name: String, descriptor: Descriptor)
    /// The name matched a row whole and this build cannot run that row.
    case notRunnable(name: String, because: String)
    /// The name matched a `[provider.*]` row, but no model was supplied.
    case endpointWithoutModel(name: String)
    /// `provider/model`, as it has always been.
    case endpoint(name: String, model: ModelBackend, provider: Provider)
    /// `row/model` against a `[cli.*]` row.
    ///
    /// Whether that row DECLARES `model_args` is deliberately not decided here:
    /// both answers are about a route that has already been selected, and
    /// keeping the judgement out of resolution is what stops the refusals
    /// becoming rules about a string again.
    case cliModel(row: String, descriptor: Descriptor, model: String)
    /// The prefix names a row this build cannot run.
    case cliModelNotRunnable(row: String, because: String)
    /// Nothing in the file answers to this name.
    case absent(name: String)

    /// A CLI row of the same name wins WHOLE, and that is not ambiguity: the
    /// name is matched against what the user actually wrote, and a row they can
    /// see in their own file is never denied on the shape of its name.
    ///
    /// A provider then beats a CLI row that shares its prefix, which costs
    /// nothing and cannot hide a model-aware row: `[provider.zen]` beside a
    /// model-aware `[cli.zen]` is refused at LOAD, so the only CLI row a
    /// provider can shadow here is one that makes no claim on `zen/x` and never
    /// did.
    static func of(_ name: String, in configuration: Configuration) -> BackendResolution {
        if let descriptor = configuration.backends[name] {
            return .exactCLI(name: name, descriptor: descriptor)
        }
        if let because = configuration.unrunnableBackends[name] {
            return .notRunnable(name: name, because: because)
        }
        if configuration.providers[name] != nil {
            return .endpointWithoutModel(name: name)
        }
        guard let split = ModelBackend(name) else { return .absent(name: name) }
        if let provider = configuration.providers[split.provider] {
            return .endpoint(name: name, model: split, provider: provider)
        }
        if let descriptor = configuration.backends[split.provider] {
            return .cliModel(row: split.provider, descriptor: descriptor, model: split.model)
        }
        if let because = configuration.unrunnableBackends[split.provider] {
            return .cliModelNotRunnable(row: split.provider, because: because)
        }
        return .absent(name: name)
    }
}
