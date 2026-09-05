import Foundation

/// `~/.cowork/config.toml`, read into the values the rest of CoworkKit already
/// speaks: CLI backends as `Descriptor`s, endpoints as `Provider`s, and
/// profiles as `Profile`s.
///
/// The file is the specification. `examples/config.toml` is the legacy file
/// verbatim, and the proof the format survived the crossing is that this reads
/// it and produces the right invocations — however few lines sit behind that.
///
/// **This is not the ADR 005 snapshot.** The existing `Configuration` predates
/// `Descriptor` and the two are the same idea twice; merging them is
/// `decisions-to-audit.md` #6 and belongs to whoever answers it, not here.
public struct Configuration: Equatable, Sendable {

    /// A key this build does not act on. Not an error — it is real
    /// configuration, valid in the format, that this build has not grown into
    /// yet — but never silently dropped either, because a key the user wrote
    /// and cowork ignored looks exactly like one that worked.
    public enum Unimplemented: Equatable, Sendable, Comparable {
        /// A key in a row this build otherwise runs. The row works; this one
        /// thing about it does not happen.
        case key(table: String, named: String)
        /// A whole row this build cannot run at all — its `task_delivery` is a
        /// real one the format has and `Invocation` cannot yet carry, or its
        /// `executable` cannot be frozen to an absolute pathname. Reported and
        /// left out of `backends`, rather than refusing the entire file: a user
        /// with four agents configured should not lose the three that work
        /// because the fourth needs a shape this build has not grown, or names a
        /// command the worker's own search path does not hold.
        case backend(named: String, because: String)
        /// Read faithfully into the descriptor and then acted on by nobody.
        /// The worst of the three to leave unsaid: the row looks implemented
        /// from every angle except the one that matters, so a user reading
        /// their own configuration would believe cowork was isolating a worker
        /// or handing it standing prose when it was doing neither.
        case parsedButNotPerformed(table: String, named: String)

        var sortKey: String {
            switch self {
            case let .key(table, named): "\(table).\(named)"
            case let .parsedButNotPerformed(table, named): "\(table).\(named)"
            case let .backend(named, _): "cli.\(named)"
            }
        }

        public static func < (a: Self, b: Self) -> Bool { a.sortKey < b.sortKey }
    }

    /// Why a file could not be loaded. Static, every one of them: a mistake in
    /// the file that stays a mistake, as opposed to a provider being
    /// unreachable, which is a fact about right now (ADR 005 clause 4).
    public enum Invalid: Error, Equatable, Sendable {
        case malformed(CoworkTOML.Malformed)
        /// Cowork could not read the file at all. A fault, not a refusal: the
        /// contents are not wrong, they are unavailable — kept apart because
        /// "your config says something invalid" and "I could not open it" need
        /// different fixes.
        case unreadable(path: String)
        case unknownKey(table: String, key: String)
        case missingKey(table: String, key: String)
        case wrongType(table: String, key: String, wanted: String)
        case unknownTaskDelivery(table: String, named: String)
        case unknownOutput(table: String, named: String)
        case unknownVerdictRule(table: String, named: String)
        /// A `[cli.*.models]` table naming a format this build has not
        /// reviewed. Its own case beside `unknownOutput` and
        /// `unknownVerdictRule`, and refused for the reason those are: the
        /// registry is CLOSED, and a plausible-looking identifier is not a
        /// reviewed one. Refusing by name lets the message enumerate what was
        /// actually on offer.
        case unknownModelsSource(table: String, named: String)
        case unknownDialect(table: String, named: String)
        case credentialNotAReference(table: String)
        /// A `[provider.*]` URL carried userinfo or a credential-shaped query
        /// parameter. Distinct from `credentialNotAReference`: that names the
        /// `credential` key, this names the URL key the secret was written under.
        /// The table and key travel; the offending bytes never do.
        case urlCarriesASecret(table: String, key: String)
        /// A `[provider.*]` `base_url` is not an HTTP(S) endpoint. Distinct
        /// from `urlCarriesASecret`: that names a credential in a URL this
        /// relay can speak; this names a scheme it cannot speak at all, or
        /// no scheme. The table and key travel; the offending bytes never do.
        case urlIsNotAnHTTPEndpoint(table: String, key: String)
        /// A `[cli.*.env]` entry whose KEY NAME says it carries a secret.
        ///
        /// The last door ADR 006 clause 1 left open, measured shut on
        /// 2026-09-02: `credential = "sk-…"` was refused, a secret in a
        /// provider's URL was refused, and `[cli.cursor.env] CURSOR_API_KEY =
        /// "…"` loaded in plaintext and was handed to the worker. Nothing in
        /// clause 1's reasoning asks which key the secret was written under.
        ///
        /// On the NAME and never the value, which is what makes it predictable:
        /// a rule reading entropy or length would refuse an innocent setting on
        /// a bad day and pass a short key on a good one. `instead` carries the
        /// route that works, because this reader has just been told the one
        /// they took does not. The key travels; the value never does.
        case environmentCarriesASecret(table: String, key: String, instead: String)
        /// A `[cli.*]` or `[provider.*]` name cannot be rendered as one
        /// operational row. `capabilities` prints `backend-id` raw, so a
        /// name that `HostileScalars` would escape is refused at load.
        /// `table` is `"cli"` or `"provider"` — never interpolated with the
        /// name — and `name` is already `HostileScalars.escaping(...)`.
        case backendNameCannotBeOneRow(table: String, name: String)
        /// A row tried to set something that decides what runs, who it runs as,
        /// or what is loaded before its own code (ADR 006 clause 6).
        case protectedEnvironmentKey(table: String, key: String)
        case noTaskToken(table: String)
        /// A row declares the flag that points a worker at its standing carrier
        /// and never names the carrier in it.
        ///
        /// Refused at LOAD, like every other malformed row: such a row would
        /// satisfy "both keys present" perfectly well, write the carrier, launch
        /// a worker that is never told where it is, and record
        /// `standing.offered=argv` for a path that never entered argv —
        /// precisely the false claim this mechanism exists to prevent, arriving
        /// through the one door it opens. ADR 005 clause 2 makes a configuration
        /// error a reason to refuse service rather than something to discover on
        /// the first dispatch.
        case standingArgsNameNoStandingFile(table: String)
        /// A row declares how a continuation handle goes back and never names
        /// the handle in it. See `standingArgsNameNoStandingFile`: the failure
        /// is the same shape, and the consequence is a resume launched with a
        /// flag and no handle whose answer would be reported as a continuation.
        case resumeArgsNameNoHandle(table: String)
        /// A row declares the flag that names which model runs and never names
        /// the model in it.
        ///
        /// Refused at LOAD, beside `resumeArgsNameNoHandle` and
        /// `standingArgsNameNoStandingFile` and for the reason both of them
        /// are: such a row satisfies "the key is present" perfectly well, takes
        /// a model at dispatch time, and hands the worker a flag pointing at
        /// whatever came next in the argv. ADR 005 clause 2 makes a
        /// configuration error a reason to refuse service rather than something
        /// to discover on the first dispatch.
        case modelArgsNameNoModel(table: String)
        /// `effort_args` that names no `{effort}`. The model's twin, and the
        /// same hazard: a flag whose value would be whatever came next.
        case effortArgsNameNoEffort(table: String)
        /// A row declares both a model mechanism and a session driver.
        ///
        /// `SessionSelection` is a driver plus bounds and holds no grammar by
        /// construction: an interactive dispatch launches through a REVIEWED
        /// DRIVER, and the row's own argv arrays are not what that driver runs.
        /// So a model-aware row with a session block would take a model on the
        /// interactive path and have nowhere to put it, and silently dropping
        /// it there is `modelArgsNameNoModel`'s failure wearing a different
        /// hat. Said plainly instead: a messageable model-CLI worker is not
        /// built.
        case modelArgsWithSessionDriver(table: String)
        /// A `[provider.*]` row and a model-aware `[cli.*]` row of one name.
        ///
        /// Both claim `zen/big-pickle` COMPLETELY and nothing in that string
        /// says which the caller meant. Precedence cannot be right in either
        /// direction — provider-first makes the CLI route permanently
        /// unreachable, CLI-first retargets an already-valid endpoint dispatch
        /// the moment somebody adds a row for something unrelated — so the
        /// collision is not resolved. It is refused where the second claimant
        /// was written.
        ///
        /// A `model_args`-free `[cli.zen]` beside `[provider.zen]` is NOT a
        /// collision and keeps working exactly as today: only model-awareness
        /// creates the second claimant.
        case modelAwareRowCollidesWithProvider(table: String, provider: String)
        /// A `[cli.*]` row that both fronts providers and names its own
        /// credential.
        ///
        /// Two complete answers to "which key does this worker get", and
        /// nothing in the file says which wins. Guessing either way hands a
        /// worker a secret its author did not choose — the row's key on a
        /// dispatch the provider list was written for, or a provider's key on a
        /// row somebody deliberately pinned to one credential. Refused where
        /// the second claim was written, exactly as the provider collision is.
        case rowFrontsProvidersAndNamesACredential(table: String)
        /// A `providers = []`. A row that fronts nothing can be dispatched no
        /// way at all — bare is refused because there is no provider to pick,
        /// and every `row/<provider>/<model>` names a provider it does not
        /// front. Refused where it was written rather than left as a row whose
        /// every dispatch fails.
        case rowFrontsNoProvider(table: String)
        /// A row fronts a provider with no `[provider.<name>]` behind it.
        ///
        /// A closed-schema fault like every other: the name resolves to
        /// nothing, so cowork could not say where that provider's credential
        /// is read from even if a caller named it. Refused where it was
        /// written, rather than discovered on the one dispatch that needs it.
        case rowFrontsUnknownProvider(table: String, provider: String)
        /// A ceiling that bounds nothing. Refused where it was written rather
        /// than clamped to something workable: a user who wrote zero or a
        /// negative meant something, and cowork guessing which would leave them
        /// running under a limit nobody chose (ADR 019 clause 9).
        case unusableBound(table: String, seconds: Int)
        /// A retention budget that bounds nothing — zero, negative, or a number
        /// no ring could ever be. Refused where it was written for the reason a
        /// ceiling is: guessing which one the user meant would be a limit
        /// nobody chose.
        case unusableBudget(table: String, key: String)
        /// One channel promised more than every channel together may hold. The
        /// inequality that makes the aggregate bound real, checked at load
        /// rather than described as coherent.
        case incoherentBudget(perSource: Int, total: Int)
        /// A `workers` key naming neither `attached` nor `detached`.
        ///
        /// Its own case beside `unknownOutput` and `unknownVerdictRule`, and
        /// refused for the reason those are: the vocabulary is CLOSED, and a
        /// plausible-looking word — `orphan`, `background`, `daemon` — is not
        /// one of the two. Refusing by name lets the message enumerate both.
        ///
        /// The alternative is the worst failure this key could have: an
        /// unreadable word falling back to the standing answer, so a machine
        /// that asked for detached workers gets attached ones and nothing says
        /// so until a session dies and takes the work with it.
        case unknownWorkerAttachment(table: String, named: String)
        /// An `[mcp.<name>]` name that cannot be one server everywhere it has to
        /// appear — a JSON object key, a segment of a dotted TOML path, and part
        /// of an `mcp__<name>` allowlist entry, all at once. `name` is already
        /// `HostileScalars.escaping(...)`.
        case toolServerNameCannotBeOneServer(table: String, name: String)
        /// The name is cowork's own — `worker`, the server every worker is
        /// handed to speak to its parent — and a file may not redefine it.
        case toolServerNameReserved(table: String, name: String)
        /// A row declares the flag that points a worker at its per-dispatch MCP
        /// config file and never names the file in it. Refused at LOAD beside
        /// `resumeArgsNameNoHandle` and `modelArgsNameNoModel`, and for the same
        /// reason: such a row satisfies "the key is present" perfectly well and
        /// then hands the worker a flag pointing at whatever came next.
        case mcpArgsNameNoConfig(table: String)
        /// A per-server fragment with no `{mcp_name}` in it. Repeated once per
        /// named server it would produce N identical elements — a fragment that
        /// cannot say which server it is about.
        case mcpServerArgsNameNoServer(table: String)
        /// An environment fragment that cannot carry one entry: it names no
        /// server, no key, or no value.
        case mcpEnvArgsNameNoEntry(table: String)
        /// An environment fragment with no per-server fragment beside it — an
        /// environment for servers this row could never load.
        case mcpEnvArgsWithoutServerArgs(table: String)
        /// A row that could PERMIT a tool server and never LOAD one.
        ///
        /// There are exactly two ways to load: a config file cowork writes
        /// (`mcp_args`), or a per-server fragment naming `{mcp_command}`. A row
        /// with neither — `mcp_server_args = ["--allowed-tools", "mcp__{mcp_name}"]`
        /// alone, say — allowlists a server nothing ever started, and the worker
        /// then looks like a model being unhelpful about a tool that was never
        /// there. That is the exact failure this whole mechanism exists to
        /// remove, so it is refused where it was written.
        case mcpServersCannotBeLoaded(table: String)
        /// A row that would load servers two ways at once — a file its harness
        /// reads AND a flag pointing at one. Nothing says which the harness
        /// honours, so nothing may claim both.
        case mcpFileAndMCPArgs(table: String)
        /// `mcp_file` is not `<directory>/<file>` relative to the worker's own
        /// directory: absolute, empty, `..`, or a bare name. Refused where it
        /// was written, because a path that could leave the workspace is a file
        /// written into somebody else's tree.
        case mcpFileNotARelativeFile(table: String, path: String)
        case mcpFileFormatUnknown(table: String, format: String, allowed: [String])
    }

    public let backends: [String: Descriptor]
    /// Backends the user declared that this build cannot run, and why.
    ///
    /// Kept as its own map rather than merely reported, because leaving the
    /// name out of the configuration entirely would have a dispatch to it
    /// answer "no such backend" while the row sits in the user's own file.
    /// The name exists; what is missing is a way to run it.
    public let unrunnableBackends: [String: String]
    /// What each ACCEPTED backend's `executable` was spelled as in the file,
    /// beside the absolute pathname it was frozen to rather than instead of it
    /// (the 2026-08-05 capabilities design, v3).
    ///
    /// Both, because neither answers the other's question: the spelling is what
    /// a person recognises in their own configuration, and the frozen pathname
    /// is what a dispatch is actually given. A row showing only one of them
    /// cannot answer "why is this not the command I meant?".
    ///
    /// Its own map rather than a field on `Descriptor` for the reason
    /// `unrunnableBackends` is one: a descriptor is what a launch needs, and a
    /// diagnostic spelling is not part of that. Every key here is a key of
    /// `backends`.
    public let configuredExecutables: [String: String]
    public let providers: [String: Provider]
    /// What each provider row's file actually SAID about its chat path, before
    /// `Provider` folded an absent one into its dialect's default.
    ///
    /// Its own map for the reason `configuredExecutables` is one: a launch does
    /// not need it, and it exists so a snapshot revision can tell a row that
    /// omitted its path from a row spelling out the identical default. Once a
    /// `Provider` exists those two are the same value, and they are not the same
    /// file — the first follows whatever the default becomes and the second
    /// does not.
    public let declaredProviderPaths: [String: String]
    public let profiles: [Profile]
    /// What this project asked to see. Absent by default: a configuration with
    /// no project file alongside it sees everything the user authorised.
    public let selection: ProfileSelection
    /// Keys this build read and did not act on, in a stable order so a caller
    /// can report them the same way twice.
    public let unimplemented: [Unimplemented]
    /// What this machine may spend keeping what its workers said. The standing
    /// budget when the file names no `[retention]` table — absent is a machine
    /// that made no choice, never a machine that chose no bound.
    public let retention: RetentionBudget
    /// The projects whose own `.cowork/roles` this user has enabled
    /// (ADR 013 clause 8), by canonical path.
    ///
    /// EMPTY is the standing answer and the safe one: a repository that arrives
    /// with role templates in it reaches nothing until somebody who is not the
    /// repository says so. It lives in the GLOBAL file only — a project that
    /// could trust itself would be a project declaring its own authority, which
    /// is exactly what ADR 004 refuses.
    public let trustedRoleProjects: [String]
    /// Cowork's own properties, as opposed to any one backend's — the
    /// `[general]` table. The standing settings when the file names none.
    public let general: GeneralSettings
    /// The MCP tool servers this user declared, by name — the `[mcp.*]` tables.
    ///
    /// EMPTY IS THE STANDING ANSWER, and a dispatch that names no server gets
    /// none. There is no built-in set and cowork invents none: a server reaches
    /// a worker because the owner wrote it down and a dispatch named it, and
    /// never because cowork thought it would help.
    public let toolServers: [String: ToolServer]
    /// Servers the user declared whose command could not be frozen to an
    /// absolute pathname, and why. Kept as its own map for the reason
    /// `unrunnableBackends` is: the NAME exists in the user's own file, so a
    /// dispatch naming it should be told what is wrong with it rather than that
    /// it does not exist.
    public let unrunnableToolServers: [String: String]

    public init(
        general: GeneralSettings = .default,
        backends: [String: Descriptor] = [:],
        unrunnableBackends: [String: String] = [:],
        configuredExecutables: [String: String] = [:],
        providers: [String: Provider] = [:],
        declaredProviderPaths: [String: String] = [:],
        profiles: [Profile] = [],
        selection: ProfileSelection = .absent,
        unimplemented: [Unimplemented] = [],
        retention: RetentionBudget = .default,
        trustedRoleProjects: [String] = [],
        toolServers: [String: ToolServer] = [:],
        unrunnableToolServers: [String: String] = [:]
    ) {
        self.toolServers = toolServers
        self.unrunnableToolServers = unrunnableToolServers
        self.general = general
        self.trustedRoleProjects = trustedRoleProjects
        self.retention = retention
        self.backends = backends
        self.unrunnableBackends = unrunnableBackends
        self.configuredExecutables = configuredExecutables
        self.providers = providers
        self.declaredProviderPaths = declaredProviderPaths
        self.profiles = profiles
        self.selection = selection
        self.unimplemented = unimplemented
    }

    /// The CLI backends this project may name, or `nil` when it selected no
    /// profiles at all and may therefore name every one (ADR 012 clause 4).
    public func visibleCLIBackends() throws(ProfileResolution.Invalid) -> Set<String>? {
        guard let visible = try resolvedVisibility() else { return nil }
        return Set(visible.compactMap {
            if case let .cli(name) = $0.identity { name } else { nil }
        })
    }

    /// The models this project may name, spelled `provider/model`, or `nil`
    /// when it selected no profiles and may name every one.
    ///
    /// This is the line the endpoint slice moved. It used to say that endpoints
    /// were left out because dispatching to a model needs the turn loop, which
    /// the build did not have; a model identity is nameable now, and clause 6
    /// binds profile filtering to dispatch for models exactly as it does for
    /// CLI rows.
    public func visibleModels() throws(ProfileResolution.Invalid) -> Set<String>? {
        guard let visible = try resolvedVisibility() else { return nil }
        return Set(visible.compactMap {
            if case let .model(provider, model) = $0.identity { "\(provider)/\(model)" }
            else { nil }
        })
    }

    /// The CLI models this project may name, spelled `row/model`, or `nil` when
    /// it selected no profiles and may name every one.
    ///
    /// SEPARATE from `visibleModels()`, and that separation is the whole of
    /// round 4's finding: authorization that cannot tell an HTTP request from a
    /// spawned process is not authorization. A profile that permitted the
    /// endpoint `zen/x` would otherwise go on permitting a CLI `zen/x` after
    /// somebody replaced the provider row with a model-aware one, without the
    /// profile ever being revisited.
    public func visibleCLIModels() throws(ProfileResolution.Invalid) -> Set<String>? {
        guard let visible = try resolvedVisibility() else { return nil }
        return Set(visible.compactMap {
            if case let .cliModel(row, model) = $0.identity { "\(row)/\(model)" }
            else { nil }
        })
    }

    /// One resolution for both questions, or `nil` for a project that selected
    /// no profiles. Two catalogues built from one snapshot could not disagree,
    /// but two spellings of the same construction eventually do.
    ///
    /// Internal rather than private so the LOAD-time check on a project's
    /// selection asks this exact question rather than a second one beside it —
    /// a fence that resolved the selection its own way could pass while the
    /// tools disagreed with it.
    func resolvedVisibility()
        throws(ProfileResolution.Invalid) -> Set<VisibleBackend>? {
        guard case .selecting = selection else { return nil }
        let catalogue = BackendCatalogue(cli: Set(backends.keys).union(unrunnableBackends.keys),
                                         providers: Set(providers.keys))
        return try ProfileResolution.visibleBackends(selecting: selection,
                                                     from: profiles, of: catalogue)
    }

    /// Whether ONE dispatch's worker outlives the session that starts it.
    ///
    /// The whole override order, in one place, most specific first:
    ///
    /// ```
    ///   asked          what this dispatch_start asked for, if it asked
    ///   row.workers    what the [cli.<row>] row says, if it says
    ///   general        what [general] says
    ///   attached       what all three saying nothing means
    /// ```
    ///
    /// A name this file never declared still gets an answer rather than a
    /// refusal: whether a worker is held is a property of THIS cowork, and a
    /// dispatch that is going to be refused for an unknown backend is refused
    /// where backends are resolved, not here.
    public func attachment(of backend: String,
                           asked: WorkerAttachment? = nil) -> WorkerAttachment {
        asked ?? backends[backend]?.workers ?? general.workers
    }

    // MARK: The closed schema — ADR 005 clause 3

    /// Keys this build reads and acts on.
    private static let cliKeys: Set<String> = [
        "executable", "args", "task_delivery", "workspace_args", "standing_file",
        "standing_args", "output", "verdict", "timeout_seconds",
        // Whether this row's workers outlive the session that started them.
        // On the ROW rather than only on `[general]` because a machine
        // ordinarily wants one answer and one exception — a long research run
        // that must survive a restart beside a linter that must not.
        "workers",
        // Both halves of the continuation contract, and the slice that gives
        // them their meaning is `follow_up`. They were accepted, reported
        // unimplemented and acted on by nothing for as long as there was no
        // tenth tool to act on them.
        "continuation_field", "resume_args",
        // The model, which belongs to the DISPATCH and not to the row. A row is
        // model-aware because it declares this and never because `{model}` was
        // sighted in `args`.
        "model_args", "effort_args",
        // CLI credential pair: where to READ the secret, and which child-env
        // KEY to write it under. Both are acted on at dispatch (ADR 006 clause 9).
        "credential", "credential_env",
        // WHICH of the owner's already-declared providers this harness fronts.
        // A harness speaking to several of them takes a different key for each,
        // and the dispatch — `row/<provider>/<model>` — is what says which.
        "providers",
        // HOW THIS HARNESS IS HANDED AN MCP TOOL SERVER. Three fragments, each
        // repeated over a different thing, because the harnesses genuinely
        // differ and one substitution token cannot stretch across them:
        //
        //   mcp_args         once per dispatch      {mcp_config}
        //   mcp_server_args  once per named server  {mcp_name} {mcp_command} {mcp_arguments}
        //   mcp_env_args     once per env entry     {mcp_name} {mcp_env_key} {mcp_env_value}
        //
        // A row declares whichever its own program takes, and no row declares
        // what a server IS — that is `[mcp.<name>]`, and it is the owner's.
        "mcp_args", "mcp_server_args", "mcp_env_args", "mcp_file", "mcp_file_format",
    ]

    /// Keys the FORMAT has and this build does not act on. Listed rather than
    /// tolerated: a key has to be one or the other, and the difference between
    /// "not implemented yet" and "you misspelled this" is the whole of clause 3.
    private static let cliKeysNotYetBuilt: Set<String> = [
        "declare_args", "prepend_exe_dir_to_path",
        "output_field", "stop_reason_field", "idle_seconds",
    ]

    /// Deliveries the format has and `Invocation` cannot yet carry.
    ///
    /// Empty while every named delivery this build admits has a matching
    /// invocation path. A misspelled name is still refused as
    /// `unknownTaskDelivery` — that is a different door, and it stays shut.
    private static let deliveriesNotYetBuilt: Set<String> = []

    /// What a `[cli.<name>.session]` sub-table may hold, and the line the
    /// live-session design draws (v3).
    ///
    /// A driver identifier and three bounded numbers. **A bounded number is
    /// inert data; a delimiter is grammar** — and grammar in a file is a file
    /// that can define success. So `delimiter`, `completion_regex`,
    /// `success_string`, `frame_template`, `result_path` and `shell` are not
    /// tolerated, not ignored, and not filed under not-yet-built: every one of
    /// them is a way for configuration to author a protocol, which is the
    /// escape hatch this abstraction becomes the moment one of them arrives.
    ///
    /// They fall out of the closed set rather than being listed as forbidden,
    /// which is the same reason the schema is closed anywhere else: a list of
    /// bad keys has to be kept up to date with everybody's imagination.
    private static let sessionKeys: Set<String> = [
        "driver", "turn_seconds", "input_wait_seconds", "total_seconds",
    ]

    /// What a `[cli.<name>.models]` sub-table may hold, and it is the session
    /// table's line drawn again: a SELECTED FORMAT and the arguments that make
    /// the program speak it.
    ///
    /// `separator`, `strip`, `field`, `pattern`, `column` and every other way
    /// of describing the shape of an answer are absent for the reason the
    /// session table's grammar keys are absent — a file that can describe how
    /// an answer is read can describe an answer. They fall out of the closed
    /// set rather than being listed as forbidden, because a list of bad keys
    /// has to be kept up to date with everybody's imagination.
    ///
    /// There is no `executable` and no ceiling either. The program is the row's
    /// own, and the bounds are cowork's: a row that could name its own timeout
    /// could name one that never expires.
    private static let modelsKeys: Set<String> = ["source", "args"]

    private static let providerKeys: Set<String> = ["base_url", "kind", "chat_path",
                                                    "models_path", "credential"]
    /// `cli_models` qualifies `cli` the way `models` qualifies `providers`, and
    /// it exists because none of the other three can say "this row, this
    /// model". A `.cli("zen")` that granted every model the row could reach
    /// would be the wildcard ADR 012 clause 2 refuses, wearing a different
    /// name; and reusing `models` for both transports would let a permission
    /// written for an endpoint survive the row becoming a spawned process.
    private static let profileKeys: Set<String> = ["cli", "providers", "models", "cli_models"]
    private static let isolateKeys: Set<String> = ["var", "seed"]

    // MARK: Loading

    public static func read(contentsOf path: String) throws(Invalid) -> Configuration {
        let document: [String: CoworkTOML.Value]
        do {
            document = try CoworkTOML.read(contentsOf: path)
        } catch .unreadable(let path) {
            throw .unreadable(path: path)
        } catch {
            throw .malformed(error)
        }
        return try read(document)
    }

    /// The same file, read from bytes somebody else acquired.
    ///
    /// ADR 032 clause 10 pins configuration to the descriptor the walk opened
    /// rather than to a pathname resolved a second time — and `CoworkTOML.read`
    /// already takes text, so the parser is untouched and only the acquisition
    /// changes.
    public static func read(source text: String) throws(Invalid) -> Configuration {
        let document: [String: CoworkTOML.Value]
        do {
            document = try CoworkTOML.read(text)
        } catch {
            throw .malformed(error)
        }
        return try read(document)
    }

    /// What the global file may contain at the top level. Anything else is a
    /// misspelling or a table this build has never heard of, and either way it
    /// would take effect as silence.
    private static let topLevelTables: Set<String> = ["general", "cli", "provider", "profile",
                                                      "retention", "roles", "mcp"]

    public static func read(_ document: [String: CoworkTOML.Value]) throws(Invalid) -> Configuration {
        // The boundary the rest of this only matters inside: without it a
        // `[providers]` or `profiels = [...]` loads perfectly and does nothing,
        // which is the exact failure the closed schema exists to prevent.
        // `schema = <integer>` is the version line the package that replaces
        // this one reads first. This build accepts it and reads nothing by it,
        // so a file written for both can carry it now.
        for key in document.keys where !topLevelTables.contains(key) && key != "schema" {
            throw .unknownKey(table: "", key: key)
        }
        if let version = document["schema"], version.integer == nil {
            throw .wrongType(table: "", key: "schema", wanted: "an integer")
        }

        var backends: [String: Descriptor] = [:]
        var unrunnable: [String: String] = [:]
        var configuredExecutables: [String: String] = [:]
        var providers: [String: Provider] = [:]
        var declaredProviderPaths: [String: String] = [:]
        var profiles: [Profile] = []
        var unimplemented: [Unimplemented] = []
        var toolServers: [String: ToolServer] = [:]
        var unrunnableToolServers: [String: String] = [:]

        // BEFORE the rows, because a row's `mcp_*` keys are about these and a
        // file is easier to reason about read top-down. Nothing here depends on
        // a row and nothing in a row depends on one of these: a server is
        // declared whether any row can carry it, and a row declares its
        // harness's grammar whether any server exists.
        for (name, value) in document["mcp"]?.table ?? [:] {
            guard ToolServer.canBeOneServer(name) else {
                throw .toolServerNameCannotBeOneServer(
                    table: "mcp", name: HostileScalars.escaping(name))
            }
            // COWORK'S OWN, and not the file's to declare. Every worker is
            // handed the `worker` server without opting in, and a file that
            // redefined it would hand a worker something else under the name
            // it was told to trust. Refused where it was written.
            guard name != ToolServer.builtInWorkerName else {
                throw .toolServerNameReserved(table: "mcp", name: name)
            }
            guard let table = value.table else {
                throw .wrongType(table: "mcp", key: name, wanted: "a table")
            }
            switch try toolServer(named: name, from: table) {
            case let .declared(server): toolServers[name] = server
            case let .unrunnable(because): unrunnableToolServers[name] = because
            }
        }

        for (name, value) in document["cli"]?.table ?? [:] {
            try refuseIfBackendNameCannotBeOneRow(name, table: "cli")
            guard let table = value.table else {
                throw .wrongType(table: "cli", key: name, wanted: "a table")
            }
            let (descriptor, spelling, skipped) = try descriptor(named: name, from: table)
            unimplemented += skipped
            if let descriptor {
                backends[name] = descriptor
                configuredExecutables[name] = spelling
            }
            for report in skipped {
                guard case let .backend(named, because) = report else { continue }
                unrunnable[named] = because
            }
        }
        for (name, value) in document["provider"]?.table ?? [:] {
            try refuseIfBackendNameCannotBeOneRow(name, table: "provider")
            guard let table = value.table else {
                throw .wrongType(table: "provider", key: name, wanted: "a table")
            }
            providers[name] = try provider(named: name, from: table)
            // Kept BEFORE `Provider` folds an absent path into its dialect's
            // default, because afterwards the two are one value and the files
            // that produced them are two.
            if let spelled = table["chat_path"]?.string {
                declaredProviderPaths[name] = spelled
            }
        }
        // Two complete claims on one name, refused where the second one was
        // written. Checked HERE rather than inside either row, because it is
        // the only place both halves are known — and after both loops, because
        // a file is refused for a collision only once everything in it parses.
        //
        // Sorted, so a file with two collisions is refused for the same one
        // twice running. A dictionary's order is not a fact about the file, and
        // a refusal that moved between reads would send two people to two
        // different lines.
        for name in backends.keys.sorted() where backends[name]?.takesModel == true {
            guard providers[name] == nil else {
                throw .modelAwareRowCollidesWithProvider(table: "cli.\(name)",
                                                         provider: "provider.\(name)")
            }
        }
        // And every provider a row FRONTS has a row of its own. Here for the
        // collision check's reason: it is the only place both halves are known.
        // Sorted twice — rows, then the names inside one — so a file with two
        // faults is refused for the same one on every read.
        for name in backends.keys.sorted() {
            for fronted in (backends[name]?.frontedProviders ?? []).sorted()
            where providers[fronted] == nil {
                throw .rowFrontsUnknownProvider(table: "cli.\(name)", provider: fronted)
            }
        }
        for (name, value) in document["profile"]?.table ?? [:] {
            guard let table = value.table else {
                throw .wrongType(table: "profile", key: name, wanted: "a table")
            }
            profiles.append(try profile(named: name, from: table))
        }

        return Configuration(general: try general(document["general"]),
                                 backends: backends, unrunnableBackends: unrunnable,
                                 configuredExecutables: configuredExecutables,
                                 providers: providers,
                                 declaredProviderPaths: declaredProviderPaths,
                                 profiles: profiles.sorted { $0.name < $1.name },
                                 unimplemented: unimplemented.sorted(),
                                 retention: try retention(document["retention"]),
                                 trustedRoleProjects: try trustedRoleProjects(document["roles"]),
                                 toolServers: toolServers,
                                 unrunnableToolServers: unrunnableToolServers)
    }

    /// What reading one `[mcp.<name>]` table came to.
    ///
    /// A command that cannot be frozen leaves the server out of `toolServers`
    /// and named in `unrunnableToolServers` with its reason — the FILE still
    /// loads, exactly as it does for a `[cli.*]` row whose executable is absent.
    /// A user with two servers must not lose the one that works because the
    /// other names a command that is not there.
    private enum ToolServerRead {
        case declared(ToolServer)
        case unrunnable(because: String)
    }

    /// One `[mcp.<name>]` table: a server the OWNER declared, whole.
    ///
    /// Closed like every other table here. There is no `url`, and that is a
    /// statement rather than a gap — see `ToolServer.keys`.
    private static func toolServer(
        named name: String,
        from table: [String: CoworkTOML.Value]
    ) throws(Invalid) -> ToolServerRead {
        let source = "mcp.\(name)"
        for key in table.keys.sorted() where !ToolServer.keys.contains(key) {
            throw .unknownKey(table: source, key: key)
        }

        guard let declared = table["command"] else {
            throw .missingKey(table: source, key: "command")
        }
        guard let command = declared.string else {
            throw .wrongType(table: source, key: "command", wanted: "a string")
        }

        // OPTIONAL and empty by default: a great many servers are a bare
        // command, and a required-but-allowed-to-be-empty key would be
        // ceremony rather than a decision anybody makes.
        var arguments: [String] = []
        if let declared = table["args"] {
            guard let argv = declared.strings else {
                throw .wrongType(table: source, key: "args", wanted: "a list of strings")
            }
            arguments = argv
        }

        // THE SERVER'S environment, not the worker's — and through exactly the
        // locks a `[cli.*.env]` entry goes through, spelled the same way so the
        // two can never come to differ. Clause 6 keeps a declaration from
        // deciding what runs; clause 1 keeps a literal secret out of a file the
        // user may commit, which matters more here than anywhere else: an MCP
        // server's environment is precisely where a token would be written.
        var environment: [String: String] = [:]
        if let declared = table["env"] {
            guard let entries = declared.table else {
                throw .wrongType(table: source, key: "env", wanted: "a table")
            }
            for key in entries.keys.sorted() {
                switch ChildEnvironment.notAdmitting(key) {
                case .protectedKey:
                    throw .protectedEnvironmentKey(table: "\(source).env", key: key)
                case let .credentialShaped(instead):
                    throw .environmentCarriesASecret(table: "\(source).env", key: key,
                                                     instead: instead)
                case .none: break
                }
                guard let string = entries[key]?.string else {
                    throw .wrongType(table: "\(source).env", key: key, wanted: "a string")
                }
                environment[key] = string
            }
        }

        // The same freeze a `[cli.*]` executable gets, and for the same reason
        // (ADR 007 clause 10): the pathname a launch is given is the one the
        // snapshot looked at, never a name resolved a second time under a search
        // path a worker has had the whole dispatch to change.
        switch ExecutableResolution.resolving(command) {
        case let .frozen(pathname, identity):
            return .declared(ToolServer(command: pathname, commandIdentity: identity,
                                        arguments: arguments, environment: environment))
        case let .refused(refusal):
            return .unrunnable(because: refusal.reason)
        }
    }

    /// The `[general]` table: cowork's own properties, or the standing ones when
    /// the file names none.
    ///
    /// ```
    ///   [general]
    ///   workers.attachment = "detached"   # or "attached", which is what absent means
    /// ```
    ///
    /// Closed like every other table here, and for the reason the top level is:
    /// a misspelled `worker = "detached"` that loaded and did nothing would be a
    /// user who believes their work survives a restart and finds out otherwise
    /// the first time a session dies.
    private static func general(
        _ declared: CoworkTOML.Value?
    ) throws(Invalid) -> GeneralSettings {
        guard let declared else { return .default }
        guard let table = declared.table else {
            throw .wrongType(table: "", key: "general", wanted: "a table")
        }
        for key in table.keys.sorted() where !GeneralSettings.keys.contains(key) {
            throw .unknownKey(table: "general", key: key)
        }
        return GeneralSettings(
            workers: try attachment(table["workers"], table: "general") ?? .standing)
    }

    /// One `workers.attachment` value, wherever it was written.
    ///
    /// ONE reader for both layers rather than two spellings of the same three
    /// lines. The table name travels in so a refusal points at the line the user
    /// wrote — `general` or `cli.<row>` — and the vocabulary is enumerated from
    /// the type rather than restated here, so a third word could never be
    /// accepted in one place and refused in the other.
    private static func attachment(
        _ declared: CoworkTOML.Value?, table: String
    ) throws(Invalid) -> WorkerAttachment? {
        guard let declared else { return nil }
        // `workers` is a GROUP, `workers.attachment = "..."`, so the next
        // property of a worker has a home beside this one rather than a second
        // top-level word to learn. A bare string is refused by name: the older
        // spelling loaded once, and a file that still carries it must be told
        // rather than silently read as nothing.
        guard let group = declared.table else {
            throw .wrongType(table: table, key: "workers",
                             wanted: "a table: workers.attachment = \(WorkerAttachment.vocabulary)")
        }
        for key in group.keys.sorted() where key != "attachment" {
            throw .unknownKey(table: "\(table).workers", key: key)
        }
        guard let word = group["attachment"] else { return nil }
        guard let spelled = word.string else {
            throw .wrongType(table: "\(table).workers", key: "attachment",
                             wanted: "a string, \(WorkerAttachment.vocabulary)")
        }
        guard let attachment = WorkerAttachment.named(spelled) else {
            throw .unknownWorkerAttachment(table: table, named: spelled)
        }
        return attachment
    }

    /// The `[roles]` table: which projects' own role directories this user has
    /// enabled (ADR 013 clause 8).
    ///
    /// ```
    ///   [roles]
    ///   projects = ["/Users/me/repos/thing"]
    /// ```
    ///
    /// Closed like every other table, and for the reason the top level is: a
    /// misspelled `project = [...]` that loaded and did nothing would be a user
    /// who believes they granted something and did not. Absolute paths only —
    /// a relative entry would mean a different project depending on where the
    /// server happened to be started, which is not a grant anybody can reason
    /// about.
    private static func trustedRoleProjects(
        _ declared: CoworkTOML.Value?
    ) throws(Invalid) -> [String] {
        guard let declared else { return [] }
        guard let table = declared.table else {
            throw .wrongType(table: "", key: "roles", wanted: "a table")
        }
        for key in table.keys.sorted() where key != "projects" {
            throw .unknownKey(table: "roles", key: key)
        }
        guard let projects = table["projects"] else { return [] }
        guard let paths = projects.strings else {
            throw .wrongType(table: "roles", key: "projects",
                             wanted: "an array of absolute project paths")
        }
        for path in paths where !path.hasPrefix("/") {
            throw .wrongType(table: "roles", key: "projects",
                             wanted: "an array of ABSOLUTE project paths; `\(path)` is not one")
        }
        return paths
    }

    /// The `[retention]` table, or the standing budget when the file names none.
    ///
    /// Every number is refused where it was written if it bounds nothing, and
    /// the one inequality that makes the aggregate bound real is checked here
    /// rather than described as coherent and left to whoever writes the file.
    ///
    /// All four values are PERFORMED, which is why nothing here reports one as
    /// parsed-but-not-performed. `sealed_bytes_total` carried that mark for as
    /// long as it bounded nothing: it was the worst of the three unimplemented
    /// kinds precisely because the row looked implemented from every angle
    /// except the one that mattered. `SealedOutputQuota` is the angle that
    /// mattered, and `SealedTranscriptAge` is `ttl_seconds`'.
    private static func retention(
        _ declared: CoworkTOML.Value?
    ) throws(Invalid) -> RetentionBudget {
        guard let declared else { return .default }
        guard let table = declared.table else {
            throw .wrongType(table: "", key: "retention", wanted: "a table")
        }
        for key in table.keys where !RetentionBudget.keys.contains(key) {
            throw .unknownKey(table: "retention", key: key)
        }

        var read: [String: Int] = [:]
        for key in RetentionBudget.byteKeys.sorted() {
            guard let value = table[key] else { continue }
            // A number too large for the platform's own integer never reaches
            // here — the format's reader refuses it as the file it is — so what
            // is left to check is the whole of what a budget can be wrong in.
            guard let bytes = value.integer else {
                throw .wrongType(table: "retention", key: key, wanted: "a whole number of bytes")
            }
            // A zero mirror source is an explicit opt-out. Unlike every other
            // byte budget, it still bounds something: it prevents the mirror
            // from being started at all.
            guard bytes > 0 || key == "live_mirror_bytes_per_source" else {
                throw .unusableBudget(table: "retention", key: key)
            }
            read[key] = bytes
        }

        // The age, refused on the same rule and for a sharper reason. Every
        // other number here leaves a user running under a limit nobody chose;
        // a guessed AGE leaves them running under one that DELETES, and there
        // is nothing to read afterwards that says which age was picked. So
        // `"90d"` is not ninety days, `"7776000"` is not seven million seconds,
        // and a fraction is somebody who meant a different unit — none of them
        // is rounded to something shorter and none is quietly ignored back to
        // the standing ninety days.
        //
        // Zero goes with the negatives rather than meaning "keep nothing": a
        // bound that bounds nothing is a configuration mistake, not an
        // instruction to delete every transcript at the next sweep.
        var age = RetentionBudget.default.ttlSeconds
        if let value = table[RetentionBudget.ageKey] {
            guard let seconds = value.integer else {
                throw .wrongType(table: "retention", key: RetentionBudget.ageKey,
                                 wanted: "a whole number of seconds")
            }
            guard seconds > 0 else {
                throw .unusableBudget(table: "retention", key: RetentionBudget.ageKey)
            }
            age = seconds
        }

        let budget = RetentionBudget(
            liveBytesPerSource: read["live_bytes_per_source"]
                ?? RetentionBudget.default.liveBytesPerSource,
            liveBytesTotal: read["live_bytes_total"] ?? RetentionBudget.default.liveBytesTotal,
            sealedBytesTotal: read["sealed_bytes_total"]
                ?? RetentionBudget.default.sealedBytesTotal,
            liveMirrorBytesPerSource: read["live_mirror_bytes_per_source"]
                ?? RetentionBudget.default.liveMirrorBytesPerSource,
            liveMirrorBytesTotal: read["live_mirror_bytes_total"]
                ?? RetentionBudget.default.liveMirrorBytesTotal,
            ttlSeconds: age)
        // One source may never promise more than every source together may
        // hold: with that inequality broken the aggregate bound is a number
        // nothing enforces, and the first dispatch admitted would exceed it.
        guard budget.liveBytesPerSource <= budget.liveBytesTotal else {
            throw .incoherentBudget(perSource: budget.liveBytesPerSource,
                                    total: budget.liveBytesTotal)
        }
        return budget
    }

    /// The project's own `./cowork.toml` — untrusted, and carrying exactly one
    /// thing this build reads (ADR 004 clause 2).
    ///
    /// Absent and empty stay distinct all the way from the file (ADR 005 clause
    /// 9): no key at all is `.absent`, and `profiles = []` is `.selecting([])`.
    public static func selection(in document: [String: CoworkTOML.Value]) throws(Invalid) -> ProfileSelection {
        // `profiels = [...]` must not read as `.absent`, which means "every
        // backend the user has". A project's typo cannot be allowed to widen
        // what that project reaches. Project-declared providers (ADR 004
        // clauses 8 and 9) are outside this build and are refused by name here
        // rather than passed over.
        for key in document.keys where key != "profiles" {
            throw .unknownKey(table: "", key: key)
        }
        guard let value = document["profiles"] else { return .absent }
        guard let names = value.strings else {
            throw .wrongType(table: "", key: "profiles", wanted: "a list of strings")
        }
        return .selecting(names)
    }

    // MARK: One row at a time

    /// One `[cli.<name>]` row: the descriptor a launch needs, the executable
    /// spelling the file carried, and everything about the row this build read
    /// and did not act on. The spelling travels beside the descriptor rather
    /// than inside it — see `configuredExecutables`.
    private static func descriptor(
        named name: String,
        from table: [String: CoworkTOML.Value]
    ) throws(Invalid) -> (descriptor: Descriptor?, configuredExecutable: String?,
                          skipped: [Unimplemented]) {
        let source = "cli.\(name)"
        var unimplemented: [Unimplemented] = []

        // Read into the descriptor and performed by nothing. Said out loud, so
        // a row declaring isolation is never mistaken for a worker that got it.
        if table["isolate"] != nil {
            unimplemented.append(.parsedButNotPerformed(table: source, named: "isolate"))
        }
        // The standing mechanism is BOTH keys, so a LONELY one is the thing
        // read and performed by nobody — and it is the worst kind of key to
        // leave unsaid, because the row looks implemented from every angle
        // except the one that matters. With both, cowork writes the carrier and
        // points the worker at it, and neither key is unbuilt any more.
        //
        // Neither shape is refused here. `examples/config.toml`'s opencode row
        // names a file and no flag, and the example is the specification — a
        // load refusal would take the shipped file with it. Its mirror is no
        // more malformed than it is. Standing prose sent to either is refused
        // at DISPATCH, by name, as `cli.standing-not-wired`.
        let namesCarrier = table["standing_file"] != nil
        let namesFlag = table["standing_args"] != nil
        if namesCarrier != namesFlag {
            unimplemented.append(.parsedButNotPerformed(
                table: source, named: namesCarrier ? "standing_file" : "standing_args"))
        }
        // The continuation mechanism is BOTH keys too, and a lonely one is the
        // same worst kind of key to leave unsaid: the row looks implemented from
        // every angle except the one that matters. Reading a handle cowork has
        // nowhere to send back, or declaring somewhere to send one it never
        // read, is a mechanism cowork cannot operate — so it says so here, and
        // `follow_up` refuses by name rather than improvising the missing half.
        let namesField = table["continuation_field"] != nil
        let namesResume = table["resume_args"] != nil
        if namesField != namesResume {
            unimplemented.append(.parsedButNotPerformed(
                table: source, named: namesField ? "continuation_field" : "resume_args"))
        }

        for key in table.keys where !cliKeys.contains(key) {
            // A sub-table is a row of its own, handled below or not at all.
            if key == "env" || key == "isolate" || key == "models" { continue }
            // A session sub-table that SELECTS A DRIVER is the live-session
            // shape and is read below. Everything else called `session` — the
            // legacy sub-table the format has always had, and the bare
            // `session = true` boolean — stays exactly what it was: a key this
            // build reads and acts on by nothing. A bare boolean was never a
            // protocol, and a legacy table selects no driver.
            if key == "session", table[key]?.table?["driver"] != nil { continue }
            guard key == "session" || cliKeysNotYetBuilt.contains(key) else {
                throw .unknownKey(table: source, key: key)
            }
            unimplemented.append(.key(table: source, named: key))
        }

        guard let executable = table["executable"] else {
            throw .missingKey(table: source, key: "executable")
        }
        guard let path = executable.string else {
            throw .wrongType(table: source, key: "executable", wanted: "a string")
        }

        guard let arguments = table["args"] else {
            throw .missingKey(table: source, key: "args")
        }
        guard let argv = arguments.strings else {
            throw .wrongType(table: source, key: "args", wanted: "a list of strings")
        }

        guard let declared = table["task_delivery"] else {
            throw .missingKey(table: source, key: "task_delivery")
        }
        guard let deliveryName = declared.string else {
            throw .wrongType(table: source, key: "task_delivery", wanted: "a string")
        }
        // A delivery the FORMAT has and this build cannot yet carry is a row
        // this build cannot run — reported, and left out of the backends rather
        // than failing the whole file. A delivery that is in neither the built
        // set nor the not-yet-built set is a misspelling, and clause 3 refuses
        // that outright.
        if deliveriesNotYetBuilt.contains(deliveryName) {
            return (nil, path, unimplemented + [.backend(
                named: name, because: "task_delivery = \(deliveryName)")])
        }
        guard let delivery = Descriptor.TaskDelivery(rawValue: deliveryName) else {
            throw .unknownTaskDelivery(table: source, named: deliveryName)
        }
        // A row delivering its task in argv and naming no place to put it would
        // launch the worker with no task at all and report whatever it printed.
        guard delivery != .argv || argv.contains(Invocation.taskToken) else {
            throw .noTaskToken(table: source)
        }

        var environment: [String: String] = [:]
        if let declaredEnvironment = table["env"] {
            guard let entries = declaredEnvironment.table else {
                throw .wrongType(table: source, key: "env", wanted: "a table")
            }
            for (key, value) in entries {
                // Refused here, where the person who wrote the line is the one
                // who sees it — rather than silently dropped at spawn, which
                // would leave a row that looks like it works and does not.
                //
                // ADR 006 clause 1 is checked before the value is so much as
                // read for its type: a secret written as a number is still a
                // secret, and "that should be a string" is advice that gets it
                // quoted and tried again.
                switch ChildEnvironment.notAdmitting(key) {
                case .protectedKey:
                    throw .protectedEnvironmentKey(table: "\(source).env", key: key)
                case let .credentialShaped(instead):
                    throw .environmentCarriesASecret(table: "\(source).env", key: key,
                                                     instead: instead)
                case .none: break
                }
                guard let string = value.string else {
                    throw .wrongType(table: "\(source).env", key: key, wanted: "a string")
                }
                environment[key] = string
            }
        }

        var workspaceArguments: [String] = []
        if let declared = table["workspace_args"] {
            guard let arguments = declared.strings else {
                throw .wrongType(table: source, key: "workspace_args",
                                 wanted: "a list of strings")
            }
            workspaceArguments = arguments
        }

        var standingFile: String?
        if let declared = table["standing_file"] {
            guard let path = declared.string else {
                throw .wrongType(table: source, key: "standing_file", wanted: "a string")
            }
            standingFile = path
        }

        var standingArguments: [String] = []
        if let declared = table["standing_args"] {
            guard let arguments = declared.strings else {
                throw .wrongType(table: source, key: "standing_args",
                                 wanted: "a list of strings")
            }
            // SUBSTRING, never whole-element. `["--rules={standing_file}"]` is
            // an ordinary spelling of the same mechanism, and an implementation
            // checking for the placeholder as a whole argument would refuse it
            // here and be wrong — plenty of real flags are spelt with an equals
            // sign.
            guard arguments.contains(where: {
                $0.contains(Invocation.standingFileToken)
            }) else {
                throw .standingArgsNameNoStandingFile(table: source)
            }
            standingArguments = arguments
        }

        var continuationField: String?
        if let declared = table["continuation_field"] {
            guard let name = declared.string else {
                throw .wrongType(table: source, key: "continuation_field", wanted: "a string")
            }
            continuationField = name
        }

        var resumeArguments: [String] = []
        if let declared = table["resume_args"] {
            guard let arguments = declared.strings else {
                throw .wrongType(table: source, key: "resume_args",
                                 wanted: "a list of strings")
            }
            // Refused at LOAD, exactly as `standing_args` naming no carrier is.
            // Such a row satisfies "both keys present" perfectly well, reads a
            // handle out of the worker's output, launches a resume with the flag
            // and no handle anywhere in the argv, and then reports whatever came
            // back — a fresh conversation wearing a follow-up's lineage, which
            // is the silent degradation ADR 016 clause 4 forbids.
            guard arguments.contains(Invocation.resumeToken) else {
                throw .resumeArgsNameNoHandle(table: source)
            }
            resumeArguments = arguments
        }

        var modelArguments: [String] = []
        if let declared = table["model_args"] {
            guard let arguments = declared.strings else {
                throw .wrongType(table: source, key: "model_args",
                                 wanted: "a list of strings")
            }
            // SUBSTRING, never whole-element — `["-m", "opencode/{model}"]` is
            // the shape this whole mechanism is FOR, and a whole-element check
            // would refuse it here and be wrong.
            //
            // Refused at LOAD exactly as `resume_args` naming no `{resume}` is:
            // such a row takes a model at dispatch time and hands the worker a
            // flag pointing at whatever came next in the argv.
            guard arguments.contains(where: { $0.contains(Invocation.modelToken) }) else {
                throw .modelArgsNameNoModel(table: source)
            }
            // A model with nowhere to go — for a driver that launches through
            // its own pipe and never runs the row's argv. `cowork-session-v1`
            // is that driver, and against it a model named at dispatch would be
            // silently dropped, which is `modelArgsNameNoModel`'s failure in a
            // different hat.
            //
            // `resume-per-turn` is the opposite shape: every turn IS the row's
            // own launch, argv and all, so the model goes exactly where a
            // one-shot dispatch puts it. Refusing it here was the rule for the
            // old driver applied to the new one, and it cost the owner the
            // whole feature — once every row took a model, no row could hold a
            // conversation, and `dispatch_reply` was refused everywhere.
            // An unknown driver keeps this refusal: nothing is known about how
            // it launches, so nothing licenses the model a place to go.
            if let selected = table["session"]?.table?["driver"]?.string,
               !(SessionDriver.named(selected)?.launchesTheRow ?? false) {
                throw .modelArgsWithSessionDriver(table: source)
            }
            modelArguments = arguments
        }

        var effortArguments: [String] = []
        if let declared = table["effort_args"] {
            guard let arguments = declared.strings else {
                throw .wrongType(table: source, key: "effort_args",
                                 wanted: "a list of strings")
            }
            // Substring, never whole-element: `["-c", "model_reasoning_effort={effort}"]`
            // is the shape this is FOR, and a whole-element check would refuse
            // it and be wrong.
            //
            // Refused at LOAD exactly as `model_args` naming no `{model}` is:
            // such a row takes an effort at dispatch and hands the worker a
            // flag pointing at whatever came next in the argv.
            guard arguments.contains(where: { $0.contains(Invocation.effortToken) }) else {
                throw .effortArgsNameNoEffort(table: source)
            }
            effortArguments = arguments
        }

        // The three MCP fragments. Each one is refused at LOAD if it cannot do
        // its own job, beside `resume_args` that names no `{resume}` and
        // `model_args` that names no `{model}` — a row whose meaning cannot be
        // established should never reach a launch (ADR 005 clause 2).
        var mcpArguments: [String] = []
        if let declared = table["mcp_args"] {
            guard let arguments = declared.strings else {
                throw .wrongType(table: source, key: "mcp_args", wanted: "a list of strings")
            }
            // SUBSTRING, like `{standing_file}` and for the identical reason:
            // `["--mcp-config={mcp_config}"]` is an ordinary spelling of the
            // same flag, and a whole-element check would refuse it and be wrong.
            guard arguments.contains(where: { $0.contains(Invocation.mcpConfigToken) }) else {
                throw .mcpArgsNameNoConfig(table: source)
            }
            mcpArguments = arguments
        }

        var mcpServerArguments: [String] = []
        if let declared = table["mcp_server_args"] {
            guard let arguments = declared.strings else {
                throw .wrongType(table: source, key: "mcp_server_args",
                                 wanted: "a list of strings")
            }
            // Without the name, repeating this fragment once per server would
            // produce N identical elements: a fragment that cannot say which
            // server it is about is not a per-server fragment.
            guard arguments.contains(where: { $0.contains(Invocation.mcpNameToken) }) else {
                throw .mcpServerArgsNameNoServer(table: source)
            }
            mcpServerArguments = arguments
        }

        var mcpEnvironmentArguments: [String] = []
        if let declared = table["mcp_env_args"] {
            guard let arguments = declared.strings else {
                throw .wrongType(table: source, key: "mcp_env_args",
                                 wanted: "a list of strings")
            }
            // All three, because one entry is a (server, key, value) and a
            // fragment missing any of them delivers the wrong thing silently:
            // no name sets it on some other server, no key or no value sets
            // nothing at all while the flag still goes out.
            guard arguments.contains(where: { $0.contains(Invocation.mcpNameToken) }),
                  arguments.contains(where: { $0.contains(Invocation.mcpEnvironmentKeyToken) }),
                  arguments.contains(where: { $0.contains(Invocation.mcpEnvironmentValueToken) })
            else {
                throw .mcpEnvArgsNameNoEntry(table: source)
            }
            // An environment for servers this row could never load. Its own
            // refusal rather than a silent no-op, because the key otherwise
            // looks like it works.
            guard !mcpServerArguments.isEmpty else {
                throw .mcpEnvArgsWithoutServerArgs(table: source)
            }
            mcpEnvironmentArguments = arguments
        }

        // THE ONE THAT MATTERS MOST, and last of the three so it sees all of
        // them. A row may take a tool server only if it has a way to LOAD one,
        // and there are exactly two: the config file cowork writes, or a
        // per-server fragment that names the command.
        //
        // A row with only `["--allowed-tools", "mcp__{mcp_name}"]` permits a
        // server nothing ever started. Measured 2026-09-04 on a real claude
        // worker: with a server loaded but not allowlisted, all 75 of its tools
        // were listed and none could be called. The mirror image — allowlisted
        // and never loaded — is worse, because there is nothing to list either,
        // and what the caller sees is a model being unhelpful about a tool that
        // was never there.
        // THE FOURTH DELIVERY FORM: a file the harness reads from its own
        // directory. Both halves or neither — a path with no shape, or a shape
        // with no path, is a row that believes it hands servers over and does
        // not.
        var mcpFile: String?
        var mcpFileFormat: ToolServerFileFormat?
        switch (table["mcp_file"], table["mcp_file_format"]) {
        case (nil, nil): break
        case (.some, nil): throw .missingKey(table: source, key: "mcp_file_format")
        case (nil, .some): throw .missingKey(table: source, key: "mcp_file")
        case let (.some(declaredPath), .some(declaredFormat)):
            guard let path = declaredPath.string else {
                throw .wrongType(table: source, key: "mcp_file", wanted: "a string")
            }
            guard let word = declaredFormat.string else {
                throw .wrongType(table: source, key: "mcp_file_format", wanted: "a string")
            }
            guard let format = ToolServerFileFormat(rawValue: word) else {
                throw .mcpFileFormatUnknown(table: source, format: HostileScalars.escaping(word),
                                            allowed: ToolServerFileFormat.allCases.map(\.rawValue))
            }
            let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard !path.hasPrefix("/"), parts.count == 2,
                  parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." })
            else {
                throw .mcpFileNotARelativeFile(table: source, path: HostileScalars.escaping(path))
            }
            guard mcpArguments.isEmpty else { throw .mcpFileAndMCPArgs(table: source) }
            mcpFile = path
            mcpFileFormat = format
        }
        let loadsAServer = !mcpArguments.isEmpty || mcpFile != nil
            || mcpServerArguments.contains(where: { $0.contains(Invocation.mcpCommandToken) })
        if !mcpServerArguments.isEmpty || !mcpEnvironmentArguments.isEmpty, !loadsAServer {
            throw .mcpServersCannotBeLoaded(table: source)
        }

        // Credential: a reference, and the variable the worker receives it in.
        // A protected destination is refused at load as the first lock (dispatch
        // re-checks with `ChildEnvironment.isProtected`).
        //
        // `credential_env` is OPTIONAL and defaults to the name the reference
        // points at, because the ordinary row writes one name twice and is not
        // making the second decision at all. It stays available, and still wins
        // where it is written, for the CLI that wants the secret under a name of
        // its own. The other half of the rule does not relax: `credential_env`
        // with no `credential` names a destination for a secret nothing points
        // at, and is refused exactly as before.
        var credential: CredentialReference?
        if let declared = table["credential"] {
            guard let value = declared.string else {
                throw .wrongType(table: source, key: "credential", wanted: "a string")
            }
            guard let reference = CredentialReference(configValue: value) else {
                throw .credentialNotAReference(table: source)
            }
            credential = reference
        }
        var credentialEnvironmentKey: String?
        if let declared = table["credential_env"] {
            guard let key = declared.string else {
                throw .wrongType(table: source, key: "credential_env", wanted: "a string")
            }
            guard !ChildEnvironment.isProtected(key) else {
                throw .protectedEnvironmentKey(table: source, key: key)
            }
            credentialEnvironmentKey = key
        }
        if credentialEnvironmentKey == nil, let reference = credential {
            // Through the same lock the stated key goes through, and not
            // around it: `credential = "env:PATH"` would otherwise hand a
            // worker its secret as the PATH it executes from — ADR 006
            // clause 6's write, arriving through a key nobody had to type.
            guard !ChildEnvironment.isProtected(reference.name) else {
                throw .protectedEnvironmentKey(table: source, key: reference.name)
            }
            credentialEnvironmentKey = reference.name
        }
        // WHICH PROVIDERS THIS HARNESS FRONTS. Read here; whether each one
        // exists is settled after both loops, because `[cli.*]` rows are read
        // before `[provider.*]` rows and this row cannot see them yet.
        var frontedProviders: [String] = []
        if let declared = table["providers"] {
            guard let names = declared.strings else {
                throw .wrongType(table: source, key: "providers",
                                 wanted: "a list of strings")
            }
            guard !names.isEmpty else { throw .rowFrontsNoProvider(table: source) }
            guard credential == nil, credentialEnvironmentKey == nil else {
                throw .rowFrontsProvidersAndNamesACredential(table: source)
            }
            // A `providers` row is dispatched as `row/<provider>/<model>` and no
            // other way, so a row with nowhere to put a model is a row no
            // dispatch can reach. Said at load rather than left to be found one
            // refusal at a time.
            guard !modelArguments.isEmpty else {
                throw .missingKey(table: source, key: "model_args")
            }
            frontedProviders = names
        }
        if credential == nil, credentialEnvironmentKey != nil {
            throw .missingKey(table: source, key: "credential")
        }

        var isolation: Descriptor.Isolation?
        if let declared = table["isolate"] {
            guard let entries = declared.table else {
                throw .wrongType(table: source, key: "isolate", wanted: "a table")
            }
            for key in entries.keys where !isolateKeys.contains(key) {
                throw .unknownKey(table: "\(source).isolate", key: key)
            }
            guard let variable = entries["var"] else {
                throw .missingKey(table: "\(source).isolate", key: "var")
            }
            guard let name = variable.string else {
                throw .wrongType(table: "\(source).isolate", key: "var", wanted: "a string")
            }
            var seed: String?
            if let declaredSeed = entries["seed"] {
                guard let path = declaredSeed.string else {
                    throw .wrongType(table: "\(source).isolate", key: "seed", wanted: "a string")
                }
                seed = ExecutableResolution.expandingTilde(path)
            }
            isolation = Descriptor.Isolation(variable: name, seed: seed)
        }

        var output = Descriptor.Output.raw
        if let declared = table["output"] {
            guard let name = declared.string else {
                throw .wrongType(table: source, key: "output", wanted: "a string")
            }
            guard let read = Descriptor.Output(configValue: name) else {
                throw .unknownOutput(table: source, named: name)
            }
            output = read
        }

        var verdict = Descriptor.VerdictRule.exitCode
        if let declared = table["verdict"] {
            guard let name = declared.string else {
                throw .wrongType(table: source, key: "verdict", wanted: "a string")
            }
            guard let read = Descriptor.VerdictRule(configValue: name) else {
                throw .unknownVerdictRule(table: source, named: name)
            }
            verdict = read
        }
        // `stop_reason_field` — the field this rule would read — is already
        // named in `cliKeysNotYetBuilt`. The VALUE is the half kept quiet: a
        // row declaring `verdict = "stop_reason"` looks implemented from every
        // angle except the one that matters, and is then judged by the exit
        // code — the default that line exists to replace. Said out loud so
        // that cannot be mistaken for a decision, and never refused: the row
        // still loads, still runs, still comes back with the rule on its
        // descriptor. Exhaustive so a fourth rule cannot join the format
        // without someone stating which side of that line it falls on.
        switch verdict {
        case .exitCode, .declaredResult:
            break
        case .stopReason:
            unimplemented.append(.parsedButNotPerformed(table: source, named: "verdict"))
        }

        // The row's own ceiling, and only the row's. Read as an integer of
        // seconds because that is what the format has said since the legacy,
        // and a duration is what the spawn actually needs.
        //
        // A row that says nothing gets NO ceiling. There is no standing one to
        // fall back to any more: a worker runs as long as its work takes unless
        // this key says otherwise.
        var bound = ExecutionBound.unbounded
        if let declared = table["timeout_seconds"] {
            guard let seconds = declared.integer else {
                throw .wrongType(table: source, key: "timeout_seconds", wanted: "a whole number of seconds")
            }
            guard seconds > 0 else { throw .unusableBound(table: source, seconds: seconds) }
            bound = ExecutionBound(total: .seconds(seconds))
        }

        // The row's session selection, if it makes one. Read BEFORE the
        // executable is frozen so a file that authors a protocol is refused as
        // a FILE — ADR 005 clause 2 makes a configuration error a reason to
        // refuse service, and a row that would merely be left out of
        // `backends` would let the server come up serving a quietly different
        // contract.
        //
        // A table with no `driver` is the LEGACY session shape the format has
        // always carried — `protocol`, `args`, `resume_args` and the rest — and
        // it is not validated here, because this build acts on none of it and
        // the key loop above has already said so. What `driver` marks is a row
        // speaking the new contract, and inside that contract nothing may be
        // authored.
        // This row's answer, or none — in which case the machine's stands. It is
        // read here rather than resolved against `[general]` because a
        // descriptor is what a LAUNCH needs and the resolution belongs to the
        // configuration that holds both layers: a row that had already absorbed
        // the machine's answer could never be told apart from one that stated
        // it, and `capabilities` would report a row as detaching workers on the
        // strength of a default it never wrote down.
        let workers = try Self.attachment(table["workers"], table: source)

        var session: SessionSelection?
        if let declared = table["session"], let entries = declared.table,
           let driver = entries["driver"] {
            for key in entries.keys where !sessionKeys.contains(key) {
                throw .unknownKey(table: "\(source).session", key: key)
            }
            guard let identifier = driver.string else {
                throw .wrongType(table: "\(source).session", key: "driver", wanted: "a string")
            }
            // Exactly what the row measured, and nothing beside it. There is no
            // standing set to merge over any more: a row declaring
            // `input_wait_seconds` alone is bounded on the human and on nothing
            // else, because a number conjured next to a declared one is a limit
            // nobody wrote down.
            let measured = try Self.measuredBounds(named: "\(source).session", from: entries)
            session = SessionSelection(
                driver: identifier,
                bounds: SessionBounds(turn: measured.turn,
                                      inputWait: measured.inputWait,
                                      total: measured.total))
        }

        // Which format this row's program speaks when asked what it offers, if
        // the row says at all. Read BEFORE the executable is frozen, exactly as
        // the session selection is and for the same reason: a file that would
        // author the reading of an answer is refused as a FILE (ADR 005 clause
        // 2), rather than merely leaving the row out of `backends` and letting
        // the server come up serving a quietly different contract.
        //
        // A row saying nothing is UNCHANGED — `nil`, and `catalogue` says
        // `not_queried` for it. That is what keeps every configuration already
        // on a user's disk loading exactly as it did.
        var models: ModelsSelection?
        if let declared = table["models"] {
            let modelsSource = "\(source).models"
            guard let entries = declared.table else {
                throw .wrongType(table: source, key: "models", wanted: "a table")
            }
            for key in entries.keys where !modelsKeys.contains(key) {
                throw .unknownKey(table: modelsSource, key: key)
            }
            guard let named = entries["source"] else {
                throw .missingKey(table: modelsSource, key: "source")
            }
            guard let identifier = named.string else {
                throw .wrongType(table: modelsSource, key: "source", wanted: "a string")
            }
            guard let reviewed = ModelsSource.named(identifier) else {
                throw .unknownModelsSource(table: source, named: identifier)
            }
            // REQUIRED, and allowed to be empty. Present-and-empty is a row
            // whose program lists its models on a bare invocation; absent is a
            // row somebody did not finish, and the two get different answers
            // rather than one guess covering both.
            guard let declaredArguments = entries["args"] else {
                throw .missingKey(table: modelsSource, key: "args")
            }
            guard let argv = declaredArguments.strings else {
                throw .wrongType(table: modelsSource, key: "args", wanted: "a list of strings")
            }
            models = ModelsSelection(source: reviewed, arguments: argv)
        }

        // LAYER ONE of the cross-layer invariant, last of all the row's checks
        // so that a file which is genuinely malformed is still refused as a
        // file: what a row NAMES is only worth deciding once everything it says
        // parses. Nothing non-absolute survives into `backends` from here, and
        // that is the statement the spawn seam is entitled to assume — and,
        // because it is only an assumption, the statement layer two
        // independently re-checks.
        let frozen: String
        // ADR 007 clause 10: the identity is recorded from the SAME look that
        // admitted the pathname, and travels into the descriptor so that layer
        // three can re-verify it immediately before the spawn.
        let frozenIdentity: FileIdentity?
        switch ExecutableResolution.resolving(path) {
        case let .frozen(pathname, identity):
            frozen = pathname
            frozenIdentity = identity
        case let .refused(refusal):
            // The ROW is refused, never the file. The name stays in
            // `unrunnableBackends` with its reason, exactly as an unbuildable
            // `task_delivery` does, so a dispatch to it can say why and a
            // capability row can report `configuration: rejected(reason)`
            // verbatim. A user with four backends does not lose the three that
            // work because the fourth names a command their worker cannot reach.
            return (nil, path, unimplemented + [.backend(named: name,
                                                         because: refusal.reason)])
        }

        return (Descriptor(executable: frozen, executableIdentity: frozenIdentity, arguments: argv,
                           taskDelivery: delivery, environment: environment,
                           workspaceArguments: workspaceArguments, standingFile: standingFile,
                           standingArguments: standingArguments,
                           isolation: isolation, output: output, verdict: verdict,
                           bound: bound, session: session,
                           continuationField: continuationField,
                           resumeArguments: resumeArguments,
                           modelArguments: modelArguments,
                           effortArguments: effortArguments,
                           mcpArguments: mcpArguments,
                           mcpServerArguments: mcpServerArguments,
                           mcpEnvironmentArguments: mcpEnvironmentArguments,
                           mcpFile: mcpFile,
                           mcpFileFormat: mcpFileFormat,
                           models: models,
                           credential: credential,
                           credentialEnvironmentKey: credentialEnvironmentKey,
                           frontedProviders: frontedProviders,
                           workers: workers),
                path,
                unimplemented)
    }

    /// The three measured session bounds, each optional and each refused where
    /// it was written if it bounds nothing.
    ///
    /// Zero and negative are refused rather than clamped, exactly as
    /// `timeout_seconds` is: a user who wrote one meant something, and cowork
    /// guessing which would leave a conversation running under a limit nobody
    /// chose (ADR 019 clause 9).
    private static func measuredBounds(
        named source: String, from entries: [String: CoworkTOML.Value]
    ) throws(Invalid) -> (turn: Duration?, inputWait: Duration?, total: Duration?) {
        var read: [String: Duration] = [:]
        for key in ["turn_seconds", "input_wait_seconds", "total_seconds"] {
            guard let declared = entries[key] else { continue }
            guard let seconds = declared.integer else {
                throw .wrongType(table: source, key: key, wanted: "a whole number of seconds")
            }
            guard seconds > 0 else { throw .unusableBound(table: source, seconds: seconds) }
            read[key] = .seconds(seconds)
        }
        return (read["turn_seconds"], read["input_wait_seconds"], read["total_seconds"])
    }

    /// ADR 008 clause 6: a URL is not a place to keep a secret. Userinfo
    /// and credential-shaped query names are refused at load; the table and
    /// key travel, the offending bytes never do.
    private static func refuseIfURLCarriesASecret(
        _ value: String, table: String, key: String
    ) throws(Invalid) {
        if urlCarriesASecret(value) {
            throw .urlCarriesASecret(table: table, key: key)
        }
    }

    /// EndpointRelay is HTTP-only: POST/GET, status from `HTTPURLResponse`,
    /// cookies disabled. A scheme it cannot speak — or no scheme — is a
    /// configuration error at load, not something URLSession will "just fetch".
    /// Comparison is case-insensitive (RFC 3986); the value is not rewritten.
    private static func refuseIfURLIsNotAnHTTPEndpoint(
        _ value: String, table: String, key: String
    ) throws(Invalid) {
        if !urlIsAnHTTPEndpoint(value) {
            throw .urlIsNotAnHTTPEndpoint(table: table, key: key)
        }
    }

    private static func urlIsAnHTTPEndpoint(_ value: String) -> Bool {
        guard let scheme = rfc3986Scheme(of: value) else { return false }
        switch scheme.lowercased() {
        case "http", "https": return true
        default: return false
        }
    }

    /// The scheme as written, up to the `://`. Nil when there is none —
    /// a path is not an HTTP endpoint. Extracted here so case-insensitivity
    /// is this reader's, not Foundation's: `URL.scheme` is already lowercased
    /// and would hide a `FILE://` that only our comparison is meant to catch.
    ///
    /// **`://` and not the first `:`, and that is a fix rather than a
    /// preference.** This reader used to stop at the colon while
    /// `urlCarriesASecret`'s fallback looked for an authority after `://`. Two
    /// notions of a URL inside one check, and a credential fell between them:
    /// `https:user:secret@host` was an HTTP endpoint by this function and had
    /// no authority by that one, so `URLComponents` saw an opaque path with no
    /// user or password, nothing inspected the `@`, and the secret LOADED.
    /// Measured before the change: `https:user:secret@host` and
    /// `https:/user:secret@host` both passed both gates.
    ///
    /// Requiring `://` also matches what the relay can actually fetch, so a
    /// value this now refuses was never one that would have worked.
    private static func rfc3986Scheme(of value: String) -> Substring? {
        guard let separator = value.range(of: "://") else { return nil }
        return value[..<separator.lowerBound]
    }

    /// A name `capabilities` would print raw that `HostileScalars` would
    /// escape is not a name. Checked first in both name loops so a later
    /// refusal cannot quote the raw key. The payload is already escaped.
    private static func refuseIfBackendNameCannotBeOneRow(
        _ name: String, table: String
    ) throws(Invalid) {
        if name.unicodeScalars.contains(where: HostileScalars.requiresEscape) {
            throw .backendNameCannotBeOneRow(
                table: table,
                name: HostileScalars.escaping(name)
            )
        }
    }

    private static func urlCarriesASecret(_ value: String) -> Bool {
        if let components = URLComponents(string: value) {
            if components.user != nil || components.password != nil {
                return true
            }
            return (components.queryItems ?? []).contains { item in
                CredentialShapedName.isACredentialQueryName(item.name)
            }
        }
        // Fail-closed: `URLComponents` answers nil for some userinfo URLs
        // (a space in the host is one). Giving up on nil would load the secret.
        // An unparseable URL with no `@` in its authority still loads.
        return rfc3986Authority(of: value)?.contains("@") == true
    }

    /// The text between `://` and the first `/`, `?` or `#`. Nil when the
    /// value has no scheme separator, so a relative path with `@` in it is
    /// not treated as an authority.
    private static func rfc3986Authority(of value: String) -> Substring? {
        guard let scheme = value.range(of: "://") else { return nil }
        let rest = value[scheme.upperBound...]
        let end = rest.firstIndex { $0 == "/" || $0 == "?" || $0 == "#" }
        return end.map { rest[..<$0] } ?? rest
    }

    private static func provider(
        named name: String,
        from table: [String: CoworkTOML.Value]
    ) throws(Invalid) -> Provider {
        let source = "provider.\(name)"
        for key in table.keys where !providerKeys.contains(key) {
            throw .unknownKey(table: source, key: key)
        }

        guard let declared = table["base_url"] else {
            throw .missingKey(table: source, key: "base_url")
        }
        guard let baseURL = declared.string else {
            throw .wrongType(table: source, key: "base_url", wanted: "a string")
        }
        try refuseIfURLCarriesASecret(baseURL, table: source, key: "base_url")
        try refuseIfURLIsNotAnHTTPEndpoint(baseURL, table: source, key: "base_url")

        // REQUIRED, and that is ADR 008 clause 8 stated close to verbatim:
        // "cowork never falls back to an OpenAI-compatible shape merely because
        // no recognised dialect was supplied". Clause 1 says a provider NAMES a
        // reviewed dialect; an omitted key is precisely no dialect supplied.
        //
        // The substitution was never only about a label. Clause 8's next
        // sentence is why: "request path, auth shape, discovery shape, and
        // response parser are selected TOGETHER by the dialect". A defaulted
        // `[provider.anthropic]` was four decisions nobody made — `v1/chat/
        // completions` instead of `v1/messages`, a bearer token instead of
        // `x-api-key`, `choices[]` instead of `content[]` — and what a user sees
        // is a provider error they blame on the provider.
        //
        // Three refusals, deliberately distinct, because they need three
        // different fixes: the key is absent, the key is not a string, the key
        // is a string that is not a dialect this build reviewed.
        guard let declared = table["kind"] else {
            throw .missingKey(table: source, key: "kind")
        }
        guard let name = declared.string else {
            throw .wrongType(table: source, key: "kind", wanted: "a string")
        }
        guard let dialect = Provider.Dialect(configValue: name) else {
            throw .unknownDialect(table: source, named: name)
        }

        var chatPath: String?
        if let declared = table["chat_path"] {
            guard let path = declared.string else {
                throw .wrongType(table: source, key: "chat_path", wanted: "a string")
            }
            try refuseIfURLCarriesASecret(path, table: source, key: "chat_path")
            chatPath = path
        }

        var modelsPath: String?
        if let declared = table["models_path"] {
            guard let path = declared.string else {
                throw .wrongType(table: source, key: "models_path", wanted: "a string")
            }
            try refuseIfURLCarriesASecret(path, table: source, key: "models_path")
            modelsPath = path
        }

        var credential: CredentialReference?
        if let declared = table["credential"] {
            guard let value = declared.string else {
                throw .wrongType(table: source, key: "credential", wanted: "a string")
            }
            // The refusal that makes a config file safe to commit: a literal
            // secret here is refused rather than used (ADR 006 clause 1).
            guard let reference = CredentialReference(configValue: value) else {
                throw .credentialNotAReference(table: source)
            }
            credential = reference
        }

        return Provider(baseURL: baseURL, dialect: dialect, chatPath: chatPath,
                        modelsPath: modelsPath, credential: credential)
    }

    private static func profile(
        named name: String,
        from table: [String: CoworkTOML.Value]
    ) throws(Invalid) -> Profile {
        let source = "profile.\(name)"
        for key in table.keys where !profileKeys.contains(key) {
            throw .unknownKey(table: source, key: key)
        }

        var members: [BackendSelector] = []
        if let declared = table["cli"] {
            guard let names = declared.strings else {
                throw .wrongType(table: source, key: "cli", wanted: "a list of strings")
            }
            members += names.map { .cli($0) }
        }
        if let declared = table["providers"] {
            guard let names = declared.strings else {
                throw .wrongType(table: source, key: "providers", wanted: "a list of strings")
            }
            members += names.map { .provider($0) }
        }
        if let declared = table["models"] {
            guard let names = declared.strings else {
                throw .wrongType(table: source, key: "models", wanted: "a list of strings")
            }
            for name in names {
                // `provider/model`, the same spelling a dispatch names. Exactly
                // one slash: `a/b/c` is not a provider called `a` serving a
                // model called `b/c`, it is a selector nobody meant to write.
                let parts = name.split(separator: "/", omittingEmptySubsequences: false)
                guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else {
                    throw .wrongType(table: source, key: "models",
                                     wanted: "provider/model selectors")
                }
                members.append(.model(provider: String(parts[0]), model: String(parts[1])))
            }
        }
        if let declared = table["cli_models"] {
            guard let names = declared.strings else {
                throw .wrongType(table: source, key: "cli_models", wanted: "a list of strings")
            }
            for name in names {
                // `row/model`, the same spelling a dispatch names, and split
                // ONCE — a model whose own name carries a slash stays whole,
                // exactly as `ModelBackend` keeps it whole at dispatch. That is
                // the one place this differs from `models`, which refuses more
                // than one slash; here the row name is what must be
                // unambiguous, and everything after the first slash is the
                // model's own business.
                let parts = name.split(separator: "/", maxSplits: 1,
                                       omittingEmptySubsequences: false)
                guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else {
                    throw .wrongType(table: source, key: "cli_models",
                                     wanted: "row/model selectors")
                }
                members.append(.cliModel(row: String(parts[0]), model: String(parts[1])))
            }
        }
        return Profile(name: name, members: members)
    }
}
