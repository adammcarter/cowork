/// How one backend is invoked, in the config file's own vocabulary (ADR 007
/// clause 2). The key names are the ones `examples/config.toml` already uses,
/// so widening the format adds fields rather than reshaping what is built on
/// top of this.
public struct Descriptor: Equatable, Sendable {

    /// Where the prompt is carried to the process. Named for the file's
    /// `task_delivery` values.
    public enum TaskDelivery: String, Equatable, Sendable {
        /// The task replaces the `{task}` argument.
        case argv
        /// The task is written to the child's stdin as raw bytes.
        case stdinRaw = "stdin_raw"
        /// The task is carried in a newline-delimited JSON user-message envelope
        /// on stdin; argv stays exactly as declared.
        case stdinJSONStreamUser = "stdin_json_stream_user"
    }

    /// How the answer is read out of what the worker printed. A closed set:
    /// configuration selects a reviewed extractor and can never author one
    /// (ADR 007 clause 2).
    ///
    /// `Codable` because a SETTLEMENT records which extractor replaced the
    /// retained transcript, and a reader is told that from the record rather
    /// than from today's configuration file. Deriving it at read time would be
    /// cowork describing a past dispatch with a present file — the same class of
    /// claim `configuration-snapshot-revision` exists to make checkable.
    public enum Output: String, Equatable, Sendable, Codable {
        case raw
        case jsonField = "json_field"
        case streamJSONResult = "stream_json_result"

        public init?(configValue: String) {
            self.init(rawValue: configValue)
        }
    }

    /// Which reviewed rule decides whether the work succeeded.
    ///
    /// Closed on purpose, and this is the load-bearing one: ADR 007 clause 5
    /// and ADR 001 clause 4 both say configuration may pick a tested rule and
    /// may never write a new success predicate. Configuration that can define
    /// failure as success is configuration that can lie.
    public enum VerdictRule: String, Equatable, Sendable {
        case exitCode = "exit_code"
        case declaredResult = "declared_result"
        case stopReason = "stop_reason"

        public init?(configValue: String) {
            self.init(rawValue: configValue)
        }
    }

    /// A per-dispatch configuration directory the worker is pointed at.
    ///
    /// Two opposite intents share one shape, which is why the seed is optional
    /// rather than defaulted. Seeded, it hands a worker a known-good config —
    /// or a credential the user deliberately placed there. Unseeded, it hands
    /// it an empty directory precisely so it CANNOT reach the user's real
    /// settings. Telling those apart matters.
    public struct Isolation: Equatable, Sendable {
        public let variable: String
        public let seed: String?

        public init(variable: String, seed: String? = nil) {
            self.variable = variable
            self.seed = seed
        }
    }

    public let executable: String
    /// WHICH FILE was at `executable` when the snapshot admitted this row —
    /// ADR 007 clause 10's "records its canonical target and filesystem
    /// identity". Dispatch re-verifies it immediately before the spawn, so a
    /// file replaced at that path after admission is refused rather than
    /// launched under a descriptor the operator reviewed.
    ///
    /// `nil` means nothing was at the path when the snapshot looked, which is
    /// an admitted row whose capability preflight reports `unavailable(absent)`
    /// rather than a rejected one. It is the one case with no recorded identity
    /// to compare against.
    public let executableIdentity: FileIdentity?
    public let arguments: [String]
    public let taskDelivery: TaskDelivery
    public private(set) var environment: [String: String]
    /// Added only when the dispatch has a workspace. A backend spawned in its
    /// workspace already needs none; one that insists on being told declares
    /// these.
    public let workspaceArguments: [String]
    /// Where standing prose is written for this dispatch, if the backend
    /// carries it by file. A path travels, never the prose: argv is readable
    /// by every process running as this user (ADR 025 clause 5).
    ///
    /// PRESENCE-SIGNALLING in this build, and nothing more. The carrier's real
    /// location is cowork's own — under its records root, outside every
    /// repository — so what this value says is that the row has a file half at
    /// all, never where the file goes.
    public let standingFile: String?
    /// The flag that points a worker at its carrier, with `{standing_file}`
    /// somewhere in it for the path cowork chose.
    ///
    /// The mechanism is BOTH keys and never one. A row naming only the file
    /// would have its pointer live in the agent's own seeded configuration,
    /// which cowork has no dispatch-time way to observe; a row naming only the
    /// flag points at a file nobody ever decided the location of. Either way
    /// standing prose sent to it is refused as `cli.standing-not-wired`.
    public let standingArguments: [String]
    public let isolation: Isolation?
    public let output: Output
    public let verdict: VerdictRule
    /// How long a dispatch to this backend may run, where the row said. Per-row
    /// rather than global because backends differ by an order of magnitude — a
    /// local model answers in seconds where a coding agent works for hours, and
    /// one number for both is either useless or dangerous (ADR 019 clause 4).
    /// Which is why there is no longer a number for both: a row that declares
    /// no `timeout_seconds` runs unbounded.
    public let bound: ExecutionBound
    /// Which reviewed session driver this row SELECTS, and the bounds it runs
    /// a conversation under. `nil` is an ordinary one-shot backend, and
    /// `dispatch(interactive: true)` against one is refused by name — the
    /// refusal ADR 016 clause 4 already requires of any unsupported operation.
    ///
    /// A selection and never an authored protocol: the identifier picks a
    /// reviewed unit that owns framing, delivery, the turn declaration and
    /// close semantics together, and the only other thing the row may carry is
    /// three bounded numbers.
    public let session: SessionSelection?
    /// Where this row's continuation handle is read from in what its worker
    /// printed — `session_id` for a `claude` row, and whatever the agent calls
    /// it for anybody else.
    ///
    /// Half of a mechanism that is BOTH keys, exactly as standing prose is.
    /// With this alone cowork could read a handle and would have no way to send
    /// it back; with `resume_args` alone it would have somewhere to put a handle
    /// it never read. Either way `follow_up` refuses by name rather than
    /// improvising the missing half.
    public let continuationField: String?
    /// How a handle goes back, with `{resume}` where it belongs.
    ///
    /// Appended after `workspace_args`, which is decided here rather than left
    /// to whoever writes the launch: ordering is observable to a real agent, so
    /// two builds that chose differently would be two products.
    public let resumeArguments: [String]
    /// Which MODEL runs, with `{model}` somewhere in it for the value a caller
    /// names at dispatch time.
    ///
    /// **A row is model-aware because it DECLARES this array, never because
    /// `{model}` was sighted in `args`.** A legacy row whose `args` already
    /// contain the literal text is not model-aware, and `generator/anything`
    /// against it stays refused — the silent upgrade a token-sighting rule
    /// would have opened is impossible rather than merely unlikely, because
    /// this key is one no existing configuration has.
    ///
    /// Substitution is SUBSTRING, which is the whole point rather than a
    /// convenience: `["-m", "opencode/{model}"]` is what confines a caller's
    /// value behind a fixed prefix, and a whole-element rule cannot express it.
    /// That confinement is the row author's choice and never cowork's
    /// guarantee.
    ///
    /// Empty is a row that takes no dispatch-time model, and a model named
    /// against one is refused rather than dropped.
    public let modelArguments: [String]
    /// The arguments that name how hard the worker should think, with
    /// `{effort}` standing where the value goes.
    ///
    /// The model's twin: same substring rule, same refusal at load when the
    /// array names no `{effort}`, same meaning when empty — a row that takes no
    /// dispatch-time effort, and an effort named against one is refused rather
    /// than dropped. Separate from `modelArguments` because the two choices are
    /// independent, and a row that had to bake either was a row per pair.
    public let effortArguments: [String]
    /// The arguments that point this harness at the per-dispatch MCP config
    /// file cowork writes, with `{mcp_config}` standing where the path goes.
    ///
    /// Rendered ONCE per dispatch, when the dispatch names at least one tool
    /// server. Substring, like `{standing_file}` and for the same reason:
    /// `["--mcp-config={mcp_config}"]` is an ordinary spelling of the flag.
    ///
    /// This is one of the two ways a server is LOADED. The file carries the
    /// server's whole definition — its command, its arguments and its
    /// environment — which is why an environment carrying anything sensitive
    /// belongs on this route rather than the other: a file at 0600 under
    /// cowork's own records is not readable by `ps`.
    public let mcpArguments: [String]
    /// The arguments repeated ONCE PER NAMED SERVER, with `{mcp_name}` for the
    /// server's name, `{mcp_command}` for its program and `{mcp_arguments}` for
    /// its argument array.
    ///
    /// Two quite different jobs share this one key, and which one a row is doing
    /// is decided by whether the fragment names `{mcp_command}`:
    ///
    /// ```
    ///   claude   ["--allowed-tools", "mcp__{mcp_name}"]           PERMITS
    ///   codex    ["-c", "mcp_servers.{mcp_name}.command={mcp_command}",
    ///             "-c", "mcp_servers.{mcp_name}.args={mcp_arguments}"]  LOADS
    /// ```
    ///
    /// One key rather than two because both are the same operation — a fragment
    /// emitted once per server — and a row that had to say which of the two it
    /// meant would be answering a question about cowork's internals rather than
    /// about its own program. What matters operationally is only whether the row
    /// can load a server at all, and `loadsToolServers` reads that off the
    /// fragment itself.
    public let mcpServerArguments: [String]
    /// The arguments repeated ONCE PER ENVIRONMENT ENTRY of each named server,
    /// with `{mcp_name}`, `{mcp_env_key}` and `{mcp_env_value}`.
    ///
    /// A third repetition level exists because it had to. Measured 2026-09-04
    /// against the real `codex` binary: `-c 'mcp_servers.s.env={"K":"v"}'` is
    /// refused (`Error loading config.toml: invalid type: string`), because a
    /// JSON object is not a TOML value; `-c 'mcp_servers.s.env.K="v"'` works and
    /// the variable reaches the server process. So a harness that takes its
    /// servers as repeated flags takes their environments one entry at a time,
    /// and a key that could only carry a whole environment could not carry one
    /// at all.
    ///
    /// **This route puts the value in argv**, where any process running as this
    /// user can read it. That is tolerable only because a credential can never
    /// be here: `[mcp.*.env]` goes through
    /// `CredentialShapedName.isACredentialEnvironmentName` at load, exactly as
    /// `[cli.*.env]` does, so a secret is refused where it was written (ADR 006
    /// clause 1). A row with a config file carries the environment in the file
    /// instead and needs none of this.
    public let mcpEnvironmentArguments: [String]
    /// Where a harness that takes its servers from A FILE IN ITS OWN DIRECTORY
    /// reads it — `.cursor/mcp.json`, `.grok/config.toml` — relative to the
    /// worker's directory, and the shape that file takes. Neither cursor nor
    /// grok has a flag for a server, so this is the fourth delivery form beside
    /// the three argv ones, and cowork writes the file per dispatch. Only ever
    /// into a PROVISIONED workspace: a caller's own tree is never written into.
    public let mcpFile: String?
    public let mcpFileFormat: ToolServerFileFormat?
    /// Which reviewed format this row's program speaks when asked what models
    /// it offers, and the arguments that make it speak — or `nil` for a row
    /// that declares no `[cli.<name>.models]` table.
    ///
    /// A SELECTION and never an authored grammar, exactly as `session` is: the
    /// identifier picks a reviewed unit that owns the whole reading of an
    /// answer, and the only other thing the row may carry is the argument
    /// array. `nil` is what makes `catalogue` say `not_queried` for the row —
    /// "cowork did not ask" — rather than inventing a way to ask.
    public let models: ModelsSelection?
    /// Where cowork READS the secret for this CLI row (`credential = "env:NAME"`).
    ///
    /// BUILDER: surface only — red tests of ADR 006 clause 9 need the field so
    /// a row can declare a reference. Wire resolution and refuse with the
    /// existing `Dispatcher.Failure.Refusal.credentialUnresolvable` /
    /// `credentialSourceFaulted` cases before any task disclosure. Do not
    /// invent new Failure cases.
    public private(set) var credential: CredentialReference?
    /// The child-environment KEY the resolved secret is written under
    /// (`credential_env = "FOO_TOKEN"`). Kept separate from the reference so
    /// the source name and the destination name cannot be collapsed.
    ///
    /// BUILDER: surface only — red tests assert the secret arrives under this
    /// key and under no other observed surface (argv, record, diagnostics).
    public private(set) var credentialEnvironmentKey: String?

    /// Whether this row's workers outlive the session that started them, or
    /// `nil` for a row that made no choice and takes the machine's.
    ///
    /// OPTIONAL rather than resolved, and that is what keeps the three layers
    /// distinguishable. A descriptor carrying `.attached` because nobody said
    /// otherwise would be indistinguishable from a row that wrote the word, so
    /// a machine that later says `detached` in `[general]` could not tell which
    /// of its rows had opted out — and `capabilities` would report a decision
    /// nobody made.
    public let workers: WorkerAttachment?

    /// The already-declared `[provider.*]` rows this HARNESS fronts, in the
    /// order the row wrote them.
    ///
    /// A harness like `opencode` speaks to several providers and needs a
    /// different key for each, and the one thing a LIST OF CREDENTIALS on the
    /// row could never say is which of them belongs to the model being
    /// dispatched. Naming the providers says it: `opencode/nvidia/nemotron`
    /// picks `[provider.nvidia]`, and its credential — that one and no other —
    /// is what the worker is born with.
    ///
    /// Mutually exclusive with `credential` at LOAD, because a row carrying
    /// both is two complete answers to "which key does this worker get" and
    /// nothing in the file says which wins.
    public let frontedProviders: [String]

    /// What cowork RESOLVED for this launch, or `nil` for a row declaring no
    /// credential — the values ADR 006 clause 7 says cowork replaces at its own
    /// output boundaries.
    ///
    /// Read back off the destination key rather than carried alongside it,
    /// because that key is exactly where `Dispatcher.admittingCLICredential`
    /// put the resolved value, and it refuses a half-declared pair outright —
    /// so a row naming a destination has one value under it and cowork is what
    /// put it there. Every other entry in this environment came out of the
    /// configuration file, and a config file is not a place a secret may be
    /// (ADR 006 clause 1), so nothing else here is a credential to redact.
    ///
    /// The narrowness IS the promise. It is what makes the claim "the values
    /// cowork resolved are not echoed back" rather than "cowork recognises
    /// secrets", which clause 8 says it does not.
    var resolvedCredential: String? {
        credentialEnvironmentKey.flatMap { environment[$0] }
    }

    public init(
        executable: String,
        executableIdentity: FileIdentity? = nil,
        arguments: [String],
        taskDelivery: TaskDelivery,
        environment: [String: String] = [:],
        workspaceArguments: [String] = [],
        standingFile: String? = nil,
        standingArguments: [String] = [],
        isolation: Isolation? = nil,
        output: Output = .raw,
        verdict: VerdictRule = .exitCode,
        bound: ExecutionBound = .unbounded,
        session: SessionSelection? = nil,
        continuationField: String? = nil,
        resumeArguments: [String] = [],
        modelArguments: [String] = [],
        effortArguments: [String] = [],
        mcpArguments: [String] = [],
        mcpServerArguments: [String] = [],
        mcpEnvironmentArguments: [String] = [],
        mcpFile: String? = nil,
        mcpFileFormat: ToolServerFileFormat? = nil,
        models: ModelsSelection? = nil,
        credential: CredentialReference? = nil,
        credentialEnvironmentKey: String? = nil,
        frontedProviders: [String] = [],
        workers: WorkerAttachment? = nil
    ) {
        self.workers = workers
        self.models = models
        self.continuationField = continuationField
        self.resumeArguments = resumeArguments
        self.modelArguments = modelArguments
        self.effortArguments = effortArguments
        self.mcpArguments = mcpArguments
        self.mcpServerArguments = mcpServerArguments
        self.mcpEnvironmentArguments = mcpEnvironmentArguments
        self.mcpFile = mcpFile
        self.mcpFileFormat = mcpFileFormat
        self.credential = credential
        self.credentialEnvironmentKey = credentialEnvironmentKey
        self.frontedProviders = frontedProviders
        self.executable = executable
        self.executableIdentity = executableIdentity
        self.arguments = arguments
        self.taskDelivery = taskDelivery
        self.environment = environment
        self.workspaceArguments = workspaceArguments
        self.standingFile = standingFile
        self.standingArguments = standingArguments
        self.isolation = isolation
        self.output = output
        self.verdict = verdict
        self.bound = bound
        self.session = session
    }

    /// Whether cowork itself OPERATES a standing mechanism for this row.
    ///
    /// Both keys, because that is the whole of what cowork can establish at
    /// dispatch time: it writes the carrier and it puts the path in the argv it
    /// launches. Anything less would claim a binding — an agent's external
    /// configuration still naming this file — that cowork cannot observe, and
    /// `capabilities` would be reporting a mechanism a caller cannot use.
    public var carriesStanding: Bool {
        standingFile != nil && !standingArguments.isEmpty
    }

    /// Whether cowork itself OPERATES a continuation mechanism for this row.
    ///
    /// Both keys, on the same rule `carriesStanding` keeps and for the same
    /// reason: this is the whole of what cowork can establish before it runs
    /// anything. It reads the handle out of the field the row names and puts it
    /// back through the arguments the row declares, and a row naming one of them
    /// declares a mechanism cowork cannot operate.
    public var carriesContinuation: Bool {
        continuationField != nil && !resumeArguments.isEmpty
    }

    /// Whether this row takes its model at DISPATCH time.
    ///
    /// One key and not two, unlike standing and continuation: there is nothing
    /// for a second half to be — the array names the flag and carries the token
    /// in the same breath, and a `model_args` that names no `{model}` never
    /// reached a descriptor at all, because the reader refuses it where the
    /// line was written.
    public var takesModel: Bool { !modelArguments.isEmpty }

    /// Whether this row's credential is chosen by the DISPATCH rather than
    /// declared by the row. Read off the list, like every other capability
    /// here, so a row cannot claim it.
    public var frontsProviders: Bool { !frontedProviders.isEmpty }

    /// This row with the selected provider's credential pair filled in — the
    /// one change a provider-fronting dispatch makes to its row.
    ///
    /// It writes the PAIR and not the secret. Everything downstream then works
    /// unchanged, because everything downstream reads the pair: the resolve
    /// order and its five answers (`admittingCredential`), the value the ring
    /// redacts (`resolvedCredential`), and the reference a detached record
    /// freezes for its adopter. A route that resolved the secret itself and
    /// pushed it into the environment would have had to teach all three about
    /// providers separately, and the one it forgot would be the one that leaks.
    ///
    /// The destination is the REFERENCE'S OWN NAME. There is no second decision
    /// to make here — a provider row has no `credential_env`, and inventing a
    /// destination for it would be cowork naming a variable nobody wrote down.
    ///
    /// A KEYLESS provider is a valid member that delivers nothing: the pair
    /// stays `(nil, nil)` and `admittingCredential` hands back the row's own
    /// environment untouched. oMLX on the LAN needs no key, and a rule that
    /// refused it would make the row this whole mechanism exists for
    /// unwritable.
    ///
    /// Copies whole, for `replacingEnvironment`'s reason: a rebuild that lists
    /// fields loses the next one somebody adds.
    func fronting(_ provider: Provider) -> Descriptor {
        var copy = self
        copy.credential = provider.credential
        copy.credentialEnvironmentKey = provider.credential?.name
        return copy
    }

    /// Whether this row takes an effort at dispatch. Read the same way
    /// `takesModel` is, and refused the same way when one is named against a
    /// row that declares none.
    public var takesEffort: Bool { !effortArguments.isEmpty }

    /// Whether this row can be handed a tool server at all.
    ///
    /// Any of the three fragments, because a row declaring one and not the
    /// others is a row whose harness needs only that one — claude needs a file
    /// and a permit and no environment flag, codex needs no file. A tool server
    /// named against a row with none of them is refused rather than dropped, on
    /// the rule every dispatch choice here keeps.
    public var takesToolServers: Bool {
        !mcpArguments.isEmpty || !mcpServerArguments.isEmpty || mcpFile != nil
    }

    /// Whether this row can LOAD a server, as opposed to merely permitting one
    /// that something else loaded.
    ///
    /// Two routes and no third: the config file cowork writes, or a per-server
    /// fragment that names the command. Read off the fragment rather than
    /// declared, so a row cannot claim it. `Configuration` refuses a row that
    /// takes servers and can load none, so a descriptor that exists and takes
    /// them satisfies this — the property is here for the reader who wants to
    /// know WHICH route, and for the environment rule below.
    public var loadsToolServers: Bool {
        !mcpArguments.isEmpty || mcpFile != nil
            || mcpServerArguments.contains { $0.contains(Invocation.mcpCommandToken) }
    }

    /// Whether this row can carry a server's ENVIRONMENT to the harness.
    ///
    /// The file carries it when there is a file; otherwise the per-entry
    /// fragment must. A server with an environment dispatched to a row with
    /// neither is refused by name rather than launched with the environment
    /// silently dropped — a server started without the variables it needs fails
    /// inside the worker, where the failure looks like the tool being broken.
    public var carriesToolServerEnvironment: Bool {
        !mcpArguments.isEmpty || !mcpEnvironmentArguments.isEmpty || mcpFile != nil
    }

    /// This row with one thing changed: the environment its worker is given.
    ///
    /// The ONLY way a row is rebuilt after admission, and it exists because the
    /// alternative — a caller naming every field by hand — lost two of them for
    /// a day: `executableIdentity` and `effortArguments` went missing from a
    /// credential-bearing row, so its executable was never re-verified before
    /// the spawn and every dispatch naming an effort on it was refused while
    /// `backend_list` said `effort: accepted`. A field added to this type next
    /// month would be lost the same way by any copy that lists fields. This one
    /// lists none.
    public func replacingEnvironment(with environment: [String: String]) -> Descriptor {
        var copy = self
        copy.environment = environment
        return copy
    }

    /// What resolving this row's credential came to, and the environment a
    /// child should be born with if it came to anything.
    ///
    /// ONE RULE, because there are now two things that start a process for a
    /// row: a dispatch and a models listing. Two copies of the order below is
    /// how one of them comes to resolve a secret before checking where it is
    /// going, or to report a source it could not read as a credential nobody
    /// set — the exact false statement ADR 032 clause 14 exists to stop.
    ///
    /// The order is the rule:
    ///
    /// ```
    ///   1. the DESTINATION, before any credential interaction at all, so a
    ///      protected key cannot become a timing oracle for whether a secret
    ///      exists.
    ///   2. RESOLVE. `nil` is absence and a throw is a source fault, and the
    ///      two stay apart: "you never set this" and "it is on the machine and
    ///      cowork could not use it" need different fixes.
    ///   3. PLACE, under the declared key and no other.
    /// ```
    func admittingCredential(from credentials: some Credentials) -> CredentialAdmission {
        switch (credential, credentialEnvironmentKey) {
        case (nil, nil):
            return .declaring(environment)
        case (nil, _):
            return .halfDeclared("credential")
        case (_, nil):
            return .halfDeclared("credential_env")
        case let (reference?, destination?):
            guard !ChildEnvironment.isProtected(destination) else {
                return .protectedDestination(destination)
            }
            let resolved: String?
            do {
                resolved = try credentials.value(of: reference)
            } catch {
                return .faulted(reference, error)
            }
            guard let secret = resolved else { return .missing(reference) }
            var admitted = environment
            admitted[destination] = secret
            return .declaring(admitted)
        }
    }

    /// The five answers `admittingCredential` can give. A word each, so a
    /// caller branches rather than parsing English — and so a renderer can
    /// decide for itself which of them a user is allowed to see.
    enum CredentialAdmission {
        /// The child environment, with a resolved secret under the row's
        /// declared key if the row declared one. **The only member carrying a
        /// secret**, which is what keeps every other one safe to render.
        case declaring([String: String])
        /// A pair, never a half. The value names the key that is MISSING.
        case halfDeclared(String)
        /// The destination decides what runs, who it runs as, or what is loaded
        /// before the program's own code. The value is the key's NAME.
        case protectedDestination(String)
        /// The reference names nothing, in any source.
        case missing(CredentialReference)
        /// A source cowork could not read, trust or parse.
        case faulted(CredentialReference, CredentialFault)
    }
}
