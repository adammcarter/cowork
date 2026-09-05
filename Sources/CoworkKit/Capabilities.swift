import Foundation

/// What this cowork can be asked to dispatch to, and what is actually known
/// about each option (ADR 016 clause 2; the 2026-08-05 capabilities design, v5).
///
/// **It looks; it does not run.** Read the configuration snapshot the running
/// server is HOLDING, ask the filesystem about each frozen launch pathname, and
/// make one bounded GET to each selected endpoint's read-only models path. No
/// process is spawned and no dispatch is recorded. The endpoint result is a live
/// observation of one moment, never a dispatch or a verdict about one.
///
/// **A row carries evidence and never a verdict.** Two layers, kept apart
/// because they answer different questions and neither can overturn the other:
///
/// ```
///   configuration     the READER's, about the snapshot this server holds.
///                     Already computed — `Configuration.unrunnableBackends`
///                     carries the refusals with their reasons — so it is
///                     reported VERBATIM and never recomputed. A second opinion
///                     here could contradict the configuration the running
///                     server is actually serving from.
///
///   launch-preflight  the FILESYSTEM's, about the frozen absolute pathname, at
///                     the instant of the look. Snapshot-relative: the file
///                     changing does not change what was admitted, and what was
///                     admitted does not change because a file changed.
///
///   reachability      the WIRE's, about whether an HTTP status arrived at the
///                     models path during this call. Timestamped and explicitly
///                     based on a live probe; never folded into configuration.
/// ```
///
/// There is deliberately NO aggregate — no `available`, no `usable`, no
/// `runnable`, no `recommended`, and no ordering that ranks the rows — because a
/// caller must not be able to read a verdict where there is only evidence.
/// `interactive` stays `declared_unverified` however good the filesystem
/// evidence looks (ADR 007 clause 8): a look can never promote a declared
/// capability to a proven one, and `resume` is a separate fact that one never
/// implies.
public struct Capabilities: Sendable {

    /// The caller asked about something that is not in the snapshot's
    /// vocabulary, and nothing was answered.
    public enum Refused: Error, Equatable, Sendable {
        /// A name outside accepted ∪ rejected ∪ endpoints.
        ///
        /// `list` settled the analogous question the other way and the answers
        /// legitimately differ: `list(backend:)` narrows HISTORY, where a name
        /// that matches nothing may simply never have been dispatched to, so an
        /// empty page is honest. This vocabulary is the CONFIGURATION — closed —
        /// and a name outside it can only mean the caller asked about something
        /// that does not exist. An empty answer would conceal the typo.
        case unknownBackend(named: String, configured: [String])
        /// Configured globally, hidden from this project by its profile
        /// selection. Named separately from `unknownBackend` because they have
        /// different fixes: one is a typo, the other is a decision somebody
        /// made about this project.
        case maskedBackend(named: String, visible: [String])
        /// The project's profile selection cannot be resolved, so nothing was
        /// enumerated — serving the whole snapshot would quietly widen reach.
        case unusableConfiguration(String)

        /// Refused BY NAME, so a caller can branch without reading English.
        public var message: String {
            switch self {
            case let .unknownBackend(named, configured):
                "unknownBackend: \(named) is not in this configuration snapshot. "
                    + "Configured: \(configured.joined(separator: ", "))"
            case let .maskedBackend(named, visible):
                "maskedBackend: \(named) is configured but not visible to this project. "
                    + "Visible: \(visible.joined(separator: ", "))"
            case let .unusableConfiguration(detail):
                "unusableConfiguration: \(detail)"
            }
        }
    }

    /// Every bound in one place, so the maximum row is a number a person can add
    /// up. The row is frozen with a maximum for the reason `list` pays for too:
    /// a budget in front of an unbounded row is not a budget.
    enum Bound {
        /// A backend name, in bytes — the same bound a list row's is under.
        static let backendBytes = 256
        /// A configured or frozen pathname, in bytes. `PATH_MAX` is 1024
        /// including the terminator, so a real path always fits whole; only a
        /// path no filesystem produced is ever cut, and the row says so.
        static let pathBytes = 1024
        /// The reader's own rejection reason, in bytes.
        static let reasonBytes = 1024
        /// A redacted endpoint, in bytes.
        static let endpointBytes = 1024
    }

    private let configuration: Configuration
    private let probe: @Sendable (Provider, String?) async -> EndpointRelay.Received
    /// How to ask, at ANSWER TIME, whether the file this snapshot came from
    /// still holds these bytes.
    ///
    /// A closure rather than the source itself, so this type keeps knowing
    /// nothing about descriptors and directory walks, and so a test can state a
    /// freshness without a filesystem. Asked afresh on every answer, because the
    /// question is about NOW: a server that looked once at startup would be
    /// making exactly the stale claim this line exists to retire.
    ///
    /// `nil` when nobody supplied a way to look — and then the answer says that
    /// rather than saying `unchanged`, because ADR 001 clause 7 forbids
    /// reporting a check that was never made.
    private let lookAtTheFile: (@Sendable () -> ConfigurationSource.Freshness)?

    public init(configuration: Configuration,
                lookingAt source: ConfigurationSource? = nil) {
        var look: (@Sendable () -> ConfigurationSource.Freshness)?
        if let source {
            look = { source.freshness() }
        }
        let probe: @Sendable (Provider, String?) async -> EndpointRelay.Received = {
            provider, credential in
            switch EndpointRelay.modelsRequest(to: provider, credential: credential,
                                               timeout: EndpointRelay.probeSeconds) {
            case let .request(request): await EndpointRelay.received(sending: request)
            case .unbuildable: EndpointRelay.Received(status: nil, body: Data(),
                                                      oversize: false, faultCode: nil)
            }
        }
        self.init(configuration: configuration, lookAtTheFile: look, probe: probe)
    }

    /// The same, with the probe substituted — for tests that must prove an
    /// endpoint was or was not consulted at all.
    init(configuration: Configuration,
         lookAtTheFile: (@Sendable () -> ConfigurationSource.Freshness)? = nil,
         probe: @escaping @Sendable (Provider, String?) async -> EndpointRelay.Received) {
        self.configuration = configuration
        self.lookAtTheFile = lookAtTheFile
        self.probe = probe
    }

    // MARK: The answer

    /// Every row the snapshot holds, or exactly the one that was asked about.
    ///
    /// The grammar is the `key: value` one `status` and `list` already render,
    /// so a caller reading one after another does not have to learn a third.
    /// Rows are separated by a blank line and start at `backend-display`; the
    /// response-level `configuration-snapshot-revision` says which configuration snapshot both
    /// the admission facts and the frozen pathnames came from.
    public func rendered(narrowedTo name: String? = nil,
                         credentials: some Credentials) async throws(Refused) -> String {
        try await answer(narrowedTo: name, credentials: credentials).text
    }

    /// The same answer as the ONE VALUE both views come off.
    ///
    /// The rows become an ARRAY under a key the text spells with a blank line.
    /// That is the one thing the structure has to name that the wire does not,
    /// and it names nothing new: a blank line between blocks IS a list, and an
    /// object is where a list has to have a key.
    public func answer(narrowedTo name: String? = nil,
                       credentials: some Credentials) async throws(Refused) -> Answer {
        // Profile filtering BEFORE enumeration (ADR 011 clause 10). A masked
        // name never reaches `configured:` and no masked provider is prepared
        // or probed. Same funnel as `Dispatcher`; unrunnable keys are included
        // because a rejected row is still inside the maskable vocabulary.
        let visible: Set<String>?
        let visibleModels: Set<String>?
        do {
            visible = try configuration.visibleCLIBackends()
            visibleModels = try configuration.visibleModels()
        } catch {
            throw .unusableConfiguration("\(error)")
        }
        let cli = Set(configuration.backends.keys.filter { visible?.contains($0) ?? true })
        let rejected = Set(configuration.unrunnableBackends.keys
            .filter { visible?.contains($0) ?? true })
        let providers = configuration.providers.filter { provider, _ in
            guard let visibleModels else { return true }
            return visibleModels.contains { ModelBackend($0)?.provider == provider }
        }
        let configured = (Array(cli) + Array(rejected) + Array(providers.keys)).sorted()
        if let name {
            if cli.contains(name) || rejected.contains(name) || providers[name] != nil {
                // Visible — render it.
            } else if configuration.backends[name] != nil
                || configuration.unrunnableBackends[name] != nil
                || configuration.providers[name] != nil {
                throw .maskedBackend(named: name, visible: configured)
            } else {
                throw .unknownBackend(named: name, configured: configured)
            }
        }

        // Decide every selected row and every pre-transport gate before the
        // first task starts. Which hosts cowork contacts therefore cannot depend
        // on which credential or endpoint happened to answer first.
        var rows: [Row] = []
        for backend in cli.sorted() where name == nil || name == backend {
            rows.append(acceptedCLI(backend, configuration.backends[backend]!))
        }
        for backend in rejected.sorted() where name == nil || name == backend {
            rows.append(rejectedCLI(backend,
                                    because: configuration.unrunnableBackends[backend]!))
        }
        var pending: [PendingProbe] = []
        for backend in providers.keys.sorted() where name == nil || name == backend {
            switch prepared(backend, providers[backend]!, credentials) {
            case let .settled(row): rows.append(row)
            case let .pending(probe): pending.append(probe)
            }
        }

        let probe = self.probe
        rows += await withTaskGroup(of: Row.self, returning: [Row].self) { group in
            for pending in pending {
                group.addTask {
                    let received = await probe(pending.provider, pending.credential)
                    return self.probed(pending, received)
                }
            }
            var probed: [Row] = []
            for await row in group { probed.append(row) }
            return probed
        }
        rows.sort { $0.backend < $1.backend }
        // The response-level block: the snapshot this answer came from, and the
        // account of what that snapshot holds and this build does not act on.
        // One block, because both are statements about the FILE rather than
        // about any row, and rows are what the blank line separates.
        //
        // `visible` and never `name`: the account does not narrow. See
        // `unimplementedAccount`.
        // WHETHER THE SNAPSHOT BEING QUOTED IS STILL WHAT IS ON DISK, beside the
        // word that quotes it — because the two facts are only useful together.
        //
        // A server acquires its configuration ONCE and holds it for its whole
        // life, which is deliberate: re-resolving the pathname is what would let
        // another party choose which file the name means. So an edit to
        // `~/.cowork/config.toml` reaches no running server, and a dozen of them
        // can be live on one machine each quoting a revision from whenever it
        // started. Nothing said so, and a reader comparing the revision against
        // the file in front of them could not tell which of the two was stale.
        //
        // DETECT AND SAY, never reload. Reloading would change what a running
        // server does underneath dispatches already launched against the old
        // snapshot — a much larger change, and a worse one.
        return Answer([.field("configuration-snapshot-revision", .exact(snapshotRevision)),
                       .field("configuration-file", .exact(Self.said(lookAtTheFile?())))]
            + unimplementedAccount(visibleTo: visible)
            + declaredToolServers()
            + [.list("backends", rows.map(\.answer))])
    }

    /// WHICH MCP TOOL SERVERS this configuration declares, by name.
    ///
    /// A RESPONSE-LEVEL block rather than a per-row one, because a server is a
    /// fact about the FILE and not about any backend: the same `oracle` is
    /// available to every row that declares a way to carry one, and repeating
    /// the list under each row would invite a reader to think otherwise.
    ///
    /// **Names, and only names.** The command a server runs and the environment
    /// it is given are the owner's business, and printing them here would put a
    /// path and a set of variables into an answer a dispatching agent reads —
    /// wider than the question, and one copy-paste away from somebody trying to
    /// send a definition back.
    ///
    /// **Said even when it is zero**, on the rule the unimplemented count keeps:
    /// a caller that has to infer "there are none" from silence cannot tell that
    /// from a build that forgot to say. And it does NOT narrow with a project
    /// profile: a server is not a backend, so nothing masks one.
    ///
    /// A declared server whose command could not be resolved is named here too,
    /// beside a word saying so. Leaving it out would tell a caller the name does
    /// not exist when it is in the owner's file — sending them to fix the wrong
    /// line, which is exactly what `tool_server_unrunnable` exists to prevent at
    /// dispatch.
    private func declaredToolServers() -> [Answer.Entry] {
        let runnable = configuration.toolServers.keys.sorted()
        let unrunnable = configuration.unrunnableToolServers.keys.sorted()
        return [.field("tool-server-count", .count(runnable.count + unrunnable.count)),
                .list("tool-servers", runnable.map { name in
                    Answer([RenderedField(name, within: Bound.backendBytes)
                                .displayEntry("tool-server"),
                            .field("tool-server-state", .exact("declared"))])
                } + unrunnable.map { name in
                    Answer([RenderedField(name, within: Bound.backendBytes)
                                .displayEntry("tool-server"),
                            .field("tool-server-state", .exact("unrunnable"))])
                })]
    }

    /// WHAT `backend_list` ANSWERS WITH, as data.
    ///
    /// The response-level block and then the rows, exactly as the text orders
    /// them. Almost every row key is optional because the three row shapes —
    /// accepted CLI, rejected CLI, endpoint — state different things about
    /// themselves, and a schema claiming a launch pathname on an endpoint would
    /// be describing a row that does not exist.
    public static var schema: AnswerSchema {
        AnswerSchema([
            .init("configuration-snapshot-revision", .string, required: true),
            .init("configuration-file", .string, required: true),
            .init("configuration-unimplemented-count", .number, required: true),
            .init("configuration-unimplemented", .list(AnswerSchema([
                .init("configuration-unimplemented-key-display", .string),
                .init("configuration-unimplemented-parsed-but-not-performed-display",
                      .string),
                .init("configuration-unimplemented-backend-display", .string),
                .init("configuration-unimplemented-backend-reason-display", .string),
            ])), required: true),
            .init("tool-server-count", .number, required: true),
            .init("tool-servers", .list(AnswerSchema([
                .init("tool-server-display", .string, required: true),
                .init("tool-server-state", .string, required: true),
            ])), required: true),
            .init("backends", .list(AnswerSchema([
                .init("backend-display", .string, required: true),
                .init("backend-id", .string, required: true),
                .init("transport", .string, required: true),
                .init("configuration-admission", .string, required: true),
                .init("configured-executable-display", .string),
                .init("launch-path-display", .string),
                .init("launch-path-truncated", .boolean),
                .init("configuration-rejection-display", .string),
                .init("endpoint-display", .string),
                .init("launch-preflight", .string, required: true),
                .init("launch-preflight-basis", .string),
                .init("reachability", .string, required: true),
                .init("reachability-http", .number),
                .init("reachability-fault", .string),
                .init("reachability-fault-value", .string),
                .init("reachability-basis", .string),
                .init("reachability-observed-at", .string),
                .init("model", .string, required: true),
                // Beside the model, and optional for the same reason its value
                // is: only a CLI row reports one, so an endpoint row states it
                // nowhere rather than stating a word about a thing it has not.
                .init("effort", .string),
                // Beside the effort, and optional for the same reason: only a
                // CLI row can be handed a tool server, so an endpoint row states
                // nothing rather than a word about a thing it has not.
                .init("tool-servers", .string),
                // Only for a row whose harness reads its servers from a file in
                // its own directory: the relative path it reads, which is also
                // the sign that tool servers on this row need a provisioned
                // workspace.
                .init("tool-servers-file", .string),
                .init("interactive", .string, required: true),
                .init("resume", .string, required: true),
                .init("session-driver-display", .string),
                .init("standing", .boolean, required: true),
                .init("standing-claim", .string, required: true),
            ])), required: true),
        ])
    }

    /// What a reader is told about the file, in words that say what was
    /// established rather than what would be reassuring.
    ///
    /// Every branch opens with the word a caller keys off — `unchanged`,
    /// `changed`, `unknown` — and then explains itself, so a machine can read
    /// the prefix and a person can read the rest.
    ///
    /// `nil` and `unreadable` are kept APART from `unchanged` deliberately.
    /// Folding either into it would be cowork reporting a check it did not make,
    /// which is the fault ADR 001 clause 7 names, pointing the other way.
    private static func said(_ freshness: ConfigurationSource.Freshness?) -> String {
        switch freshness {
        case .unchanged:
            "unchanged: this snapshot is what is on disk now"
        case .changed:
            "changed: the file has been edited since this server read it, and this server is "
                + "still running the snapshot above — restart it to pick the edit up"
        case let .unreadable(because):
            "unknown: the file could not be read to compare (\(because)), so whether this "
                + "snapshot is current has not been established"
        case nil:
            "unknown: this server was given no way to look, so whether this snapshot is "
                + "current has not been established"
        }
    }

    /// One row and the name it is about, kept beside its text so narrowing and
    /// ordering are decided on the raw name rather than on the rendering — an
    /// escaped name is for a reader, not for a comparison.
    private struct Row: Sendable {
        let backend: String
        let answer: Answer

        var text: String { answer.text }
    }

    /// A provider whose local gates have all passed and whose request belongs in
    /// this call's contact set.
    private struct PendingProbe: Sendable {
        let backend: String
        let provider: Provider
        let credential: String?
    }

    /// The two outcomes of preparing one provider. A settled row never enters a
    /// task group, which is what makes `not_probed` mean no request was made.
    private enum PreparedProbe: Sendable {
        case settled(Row)
        case pending(PendingProbe)
    }

    /// Why cowork holds no wire observation it can stand behind.
    private enum NotProbedFault: String, Sendable {
        case credentialMissing = "credential_missing"
        case credentialUnusable = "credential_unusable"
        case noModelsPath = "no_models_path"
        case probeAbandoned = "probe_abandoned"
    }

    /// The live evidence rendered on one endpoint row.
    private enum Reachability: Sendable {
        case reachable(status: Int, observedAt: String)
        case unreachable(fault: Catalogue.Fault, observedAt: String)
        case notProbed(fault: NotProbedFault, detail: String? = nil)

        var lines: [Answer.Entry] {
            switch self {
            case let .reachable(status, observedAt):
                [.field("reachability", .exact("reachable")),
                 .field("reachability-http", .count(status)),
                 .field("reachability-basis", .exact("live_probe")),
                 .field("reachability-observed-at", .exact(observedAt))]
            case let .unreachable(fault, observedAt):
                [.field("reachability", .exact("unreachable")),
                 .field("reachability-fault", .exact(fault.rawValue)),
                 .field("reachability-basis", .exact("live_probe")),
                 .field("reachability-observed-at", .exact(observedAt))]
            case let .notProbed(fault, detail):
                [.field("reachability", .exact("not_probed")),
                 .field("reachability-fault", .exact(fault.rawValue))]
                    + (detail.map { [Answer.Entry.field("reachability-fault-value",
                                                        .exact($0))] } ?? [])
            }
        }
    }

    // MARK: One row of each shape

    private func acceptedCLI(_ name: String, _ descriptor: Descriptor) -> Row {
        let frozen = RenderedField(descriptor.executable, within: Bound.pathBytes)
        let configured = configuration.configuredExecutables[name] ?? descriptor.executable
        return Row(backend: name, answer: Answer([
            display(name),
            identifier(name),
            .field("transport", .exact("cli")),
            .field("configuration-admission", .exact("accepted")),
            // Both, and neither substituted for the other.
            RenderedField(configured, within: Bound.pathBytes)
                .displayEntry("configured-executable"),
            frozen.displayEntry("launch-path"),
            // Said plainly rather than implied: a value cut without saying is a
            // value a caller would copy back.
            .field("launch-path-truncated", .flag(frozen.truncated)),
            // The observation is about the exact pathname stored in the
            // snapshot — evidence about a NAME, never about the bytes behind it.
            .field("launch-preflight",
                   .exact(LaunchPreflight.of(descriptor.executable).wire)),
            .field("launch-preflight-basis", .exact("filesystem_check")),
            // Not `not_checked`: a CLI backend is never contacted, so claiming a
            // contact was even possible would be about nothing.
            .field("reachability", .exact("not_applicable")),
            Self.model(descriptor.takesModel ? .accepted : .notDeclared),
            // Beside the model and read the same way. A dispatcher choosing a
            // backend needs to know an effort is takeable BEFORE it names one,
            // because naming one against a row that declares none is refused.
            Self.effort(descriptor.takesEffort ? .accepted : .notDeclared),
            // WHETHER THIS ROW CAN CARRY A TOOL SERVER, read exactly as the two
            // above are and for the same reason: naming one against a row that
            // declares no `mcp_*` fragment is refused, so a caller choosing a
            // backend has to be able to see it BEFORE it names one.
            Self.toolServers(descriptor.takesToolServers ? .accepted : .notDeclared),
        ] + (descriptor.mcpFile.map {
            // HOW this row is handed them, when it is by a file its harness reads
            // from its own directory: that route works only into a workspace
            // cowork provisioned, and a caller choosing this row for a dispatch
            // into its own tree has to be able to see that before naming one.
            [Self.toolServersFile($0)]
        } ?? [])
            // WHICH PROVIDERS this harness fronts, and only for a row that
            // fronts any. Read exactly as the model and the effort beside it
            // and for their reason: naming a provider this row does not front
            // is refused, and a bare dispatch to it is refused too, so a caller
            // choosing a backend has to be able to see the list BEFORE it names
            // one. Absent on a row that fronts none, rather than empty — an
            // empty field reads as "no providers reachable", which is a
            // different and false statement about an ordinary row.
            + (descriptor.frontsProviders
                ? [.field("providers",
                          .exact(descriptor.frontedProviders.joined(separator: ", ")))]
                : [])
            + Self.conversation(descriptor.session, resuming: descriptor.carriesContinuation)
            + Self.standing(descriptor.carriesStanding ? .cliOperated : .cliNotWired)))
    }

    private func rejectedCLI(_ name: String, because reason: String) -> Row {
        Row(backend: name, answer: Answer([
            display(name),
            identifier(name),
            .field("transport", .exact("cli")),
            .field("configuration-admission", .exact("rejected")),
            // The reader's own words, carried across unchanged.
            RenderedField(reason, within: Bound.reasonBytes)
                .displayEntry("configuration-rejection"),
            // No filesystem word on a row the configuration refused, however
            // flattering a fresh look would be — and no launch pathname either,
            // because a row the reader would not stand behind has none.
            .field("launch-preflight", .exact("not_performed(configuration_rejected)")),
            .field("reachability", .exact("not_applicable")),
            // A row the reader would not stand behind declares nothing this
            // build will act on. Reporting `required` here would send a caller
            // to name a model for a backend that cannot run at all.
            Self.model(.notDeclared),
        ]
            // A row the reader would not stand behind declares nothing this
            // build will act on, whatever its session sub-table said — the
            // descriptor it would have travelled in was never made.
            + Self.conversation(nil)
            + Self.standing(.cliNotWired)))
    }

    /// Resolve every local gate in Catalogue's order, without starting a probe.
    private func prepared(_ backend: String, _ provider: Provider,
                          _ credentials: some Credentials) -> PreparedProbe {
        guard provider.modelsPath != nil else {
            return .settled(endpoint(backend, provider,
                                     .notProbed(fault: .noModelsPath)))
        }
        let credential: String?
        do {
            credential = try provider.resolvedCredential(from: credentials)
        } catch {
            // A plain `catch` rather than `catch let error as Provider.Unusable`.
            // The typed spelling crashes SILGenCleanup on this toolchain.
            switch error {
            case let .credentialMissing(reference):
                return .settled(endpoint(
                    backend, provider,
                    .notProbed(fault: .credentialMissing,
                               detail: Catalogue.spelled(reference))))
            case let .credentialUnusable(reference, _):
                return .settled(endpoint(
                    backend, provider,
                    .notProbed(fault: .credentialUnusable,
                               detail: Catalogue.spelled(reference))))
            }
        }
        return .pending(PendingProbe(backend: backend, provider: provider,
                                     credential: credential))
    }

    /// Judge transport evidence in the probe's own order. A status outranks
    /// everything that followed it; only an abandoned receive with no status is
    /// not-probed. The transport TABLE is Catalogue's, but its oversize-first
    /// listing judgement deliberately is not.
    private func probed(_ pending: PendingProbe,
                        _ received: EndpointRelay.Received) -> Row {
        let reachability: Reachability
        if let status = received.status {
            reachability = .reachable(status: status, observedAt: Self.observedAt())
        } else if received.faultCode == NSURLErrorCancelled {
            reachability = .notProbed(fault: .probeAbandoned)
        } else if let code = received.faultCode {
            reachability = .unreachable(fault: Catalogue.transport(code),
                                        observedAt: Self.observedAt())
        } else {
            reachability = .unreachable(fault: .transportFault,
                                        observedAt: Self.observedAt())
        }
        return endpoint(pending.backend, pending.provider, reachability)
    }

    private static func observedAt() -> String {
        ISO8601DateFormatter().string(from: Date())
    }

    private func endpoint(_ name: String, _ provider: Provider,
                          _ reachability: Reachability) -> Row {
        var lines: [Answer.Entry] = [display(name), identifier(name),
                                     .field("transport", .exact("endpoint")),
                                     .field("configuration-admission", .exact("accepted"))]
        // Scheme, host and port only. `base_url` is a free string somebody wrote
        // in a file: a caller could put `https://user:token@host/v1?key=…` there,
        // and diagnostics are a sink a secret may not enter (ADR 006 clause 4).
        // A URL this cannot take apart is reported as no endpoint at all rather
        // than echoed — the row loses a convenience; echoing it could lose a key.
        if let redacted = Self.redacted(provider.baseURL) {
            lines.append(RenderedField(redacted, within: Bound.endpointBytes)
                .displayEntry("endpoint"))
        }
        lines += [
            // There is no process image, so a filesystem word would be about
            // nothing.
            .field("launch-preflight", .exact("not_applicable")),
        ]
        lines += reachability.lines
        lines += [
            // An endpoint has always taken its model at dispatch time — that is
            // what `provider/model` IS, and the shape CLI rows are being made
            // consistent with. Said here rather than left out, so absence is
            // never something a caller has to interpret.
            Self.model(.required),
        ]
        // An endpoint holds no conversation this build can drive: a session
        // driver frames a worker's stdin, and an endpoint has none. Said as
        // `not_declared` rather than left out, so every row answers the same
        // two questions.
        return Row(backend: name, answer: Answer(lines + Self.conversation(nil)
            + Self.standing(.endpointInRequest)))
    }

    /// What this row can be given standing instructions, and what that claim is
    /// worth.
    ///
    /// The two are separate lines because they are separate facts, and the
    /// second is the one that stops the first being read as a promise. ADR 025
    /// clause 4: absence is a CAPABILITY fact, not a runtime surprise — a caller
    /// must be able to find out BEFORE dispatching that a backend will refuse.
    private enum Standing {
        /// Both keys, so cowork itself writes the carrier and puts the path in
        /// the argv it launches.
        case cliOperated
        /// No mechanism cowork operates. A row with one key alone is here too:
        /// its pointer would live in the agent's own seeded configuration,
        /// which cowork has no dispatch-time way to observe, and claiming
        /// otherwise would be claiming a binding nobody established.
        case cliNotWired
        /// Cowork owns the message list, so the prose rides in the request.
        case endpointInRequest

        var isCapable: Bool {
            switch self {
            case .cliOperated, .endpointInRequest: true
            case .cliNotWired: false
            }
        }

        /// Deliberately three words and not two. `endpoint.standing-in-request`
        /// is a DIFFERENT claim from `cli.standing-unverified` rather than a
        /// stronger one: one is about a request cowork sent, the other about a
        /// file it can never watch being opened.
        var claim: String {
            switch self {
            case .cliOperated: "cli.standing-unverified"
            case .cliNotWired: "cli.standing-not-wired"
            case .endpointInRequest: "endpoint.standing-in-request"
            }
        }
    }

    /// Whether this row takes a dispatch-time model, so a caller can tell `zen`
    /// from `zen/<model>` without reading the user's TOML.
    ///
    /// Without it the two refusals this slice adds are both discoverable only
    /// by tripping over them: an agent that names `zen` is refused for wanting
    /// a model, an agent that names `zen/x` against a plain row is refused for
    /// supplying one, and nothing anywhere told it which shape the row wanted.
    ///
    /// Two words rather than a boolean, on the rule `standing` already keeps:
    /// the value says what a caller must DO, and `true`/`false` would leave
    /// "does it take one, or does it need one?" to be guessed.
    private enum Model: String {
        /// The row declares the mechanism, so a caller MAY name a model and the
        /// harness chooses when nobody does.
        ///
        /// This said `required` until 2026-09-03, when a bare dispatch to such
        /// a row stopped being refused — and the word had gone stale in the one
        /// way that matters, because a caller reading it would believe they had
        /// to name a model they did not have.
        case accepted
        /// The row declares none, so naming one is a mistake rather than an
        /// extra.
        case notDeclared = "not_declared"
        /// An endpoint IS `provider/model`, so there is no dispatch without one.
        case required
    }

    private static func model(_ model: Model) -> Answer.Entry {
        .field("model", .exact(model.rawValue))
    }

    /// Read exactly as the model beside it, and sharing its vocabulary because
    /// the question is the same one: may a caller name this, and must they.
    private static func effort(_ effort: Model) -> Answer.Entry {
        .field("effort", .exact(effort.rawValue))
    }

    /// Read exactly as the model and the effort beside it, sharing their
    /// vocabulary because the question is the same one: may a caller name this.
    private static func toolServers(_ servers: Model) -> Answer.Entry {
        .field("tool-servers", .exact(servers.rawValue))
    }

    private static func toolServersFile(_ path: String) -> Answer.Entry {
        .field("tool-servers-file", .exact(path))
    }

    private static func standing(_ standing: Standing) -> [Answer.Entry] {
        [.field("standing", .flag(standing.isCapable)),
         .field("standing-claim", .exact(standing.claim))]
    }

    /// What this row DECLARES about holding a conversation, and about resuming
    /// a finished one.
    ///
    /// The fields were absent while the snapshot could not tell a declaration
    /// from its absence: `Descriptor` recorded no session at all, so
    /// `configured_unverified` claimed a declaration nobody wrote, and
    /// `not_declared` would have been the same lie facing the other way. A row
    /// either SELECTS a reviewed session driver or it does not, so the answer
    /// is now a fact about the snapshot.
    ///
    /// `declared_unverified` however good the evidence looks (ADR 007 clause
    /// 8): a look at a file is never a handshake with a worker, and this tool
    /// looks and does not run.
    ///
    /// `resume` is a SEPARATE fact and one never implies the other — a worker
    /// can hold a conversation and be unable to resume a finished one, or the
    /// reverse.
    ///
    /// It said `not_declared` for every row while no row COULD declare it, which
    /// was a fact about the format and not a verdict about the backend. A row
    /// naming both `continuation_field` and `resume_args` declares it now, and a
    /// tool that went on reporting the absence would be describing the format it
    /// replaced. `declared_unverified` on the same rule the line above keeps: a
    /// look at a file is never a resume, and this tool looks and does not run.
    private static func conversation(_ session: SessionSelection?,
                                     resuming: Bool = false) -> [Answer.Entry] {
        var lines: [Answer.Entry] = [
            .field("interactive",
                   .exact(session == nil ? "not_declared" : "declared_unverified")),
            .field("resume", .exact(resuming ? "declared_unverified" : "not_declared")),
        ]
        // Which driver, when there is one. The identifier alone: a caller
        // choosing a backend needs to know which protocol it speaks, and the
        // frozen fingerprint is a detail about one dispatch that belongs to
        // `status`.
        //
        // THROUGH THE RENDERER, like every other free string somebody wrote in
        // a file. `backend-id` travels bare and is the exception rather than
        // the rule — a backend name is a TOML table key, so it could not have
        // carried a newline into the snapshot in the first place — but `driver`
        // is a VALUE, and rows here are joined by a blank line. Unrendered, a
        // configured driver could forge fields and whole rows in the one
        // surface a caller uses to decide what to run.
        if let session {
            lines.append(RenderedField(session.driver, within: Bound.reasonBytes)
                .displayEntry("session-driver"))
        }
        return lines
    }

    /// The identifier itself, unrendered, beside the rendered one.
    ///
    /// The audit's first finding, and the hole was functional rather than
    /// cosmetic: this tool exists to CHOOSE a backend before dispatching, and
    /// `backend-display` is escaped presentation text — a name carrying a
    /// backslash or a control renders transformed and would name a different
    /// backend if it were copied back. `list` could send a caller to `status`
    /// for exact values; there is no such record here, because the whole point
    /// is that no dispatch has happened yet.
    ///
    /// Safe bare because the reader already refuses what could not travel: a
    /// backend name is a TOML table key, and one carrying a newline or a
    /// control could not have been admitted to the snapshot in the first place.
    private func identifier(_ name: String) -> Answer.Entry {
        .field("backend-id", .exact(name))
    }

    private func display(_ name: String) -> Answer.Entry {
        RenderedField(name, within: Bound.backendBytes).displayEntry("backend")
    }

    /// A configured endpoint as the three parts that identify it, and not one
    /// part more — no userinfo, no path, no query, no fragment. `nil` when the
    /// value is not a URL with a scheme and a host, because there is then no
    /// safe way to say anything about it.
    ///
    /// A URL that named no port does not acquire one: 443 would be cowork
    /// stating something the configuration did not.
    static func redacted(_ baseURL: String) -> String? {
        guard let parts = URLComponents(string: baseURL),
              let scheme = parts.scheme, let host = parts.host, !host.isEmpty
        else { return nil }
        return "\(scheme)://\(host)" + (parts.port.map { ":\($0)" } ?? "")
    }

    // MARK: What this build read and does not act on

    /// Every key the reader recorded as unbuilt, and how many of them this
    /// project is entitled to be told about.
    ///
    /// `Configuration.Unimplemented` says in its own words why it exists: a key
    /// is "never silently dropped either, because a key the user wrote and
    /// cowork ignored looks exactly like one that worked". Until this line the
    /// whole mechanism was a fact cowork kept to itself — the reader recorded
    /// every entry faithfully, and nothing in `Sources/Cowork` ever read one
    /// back, so the only readers in the repository were the library's own tests.
    /// A record nobody is shown is bookkeeping, not honesty.
    ///
    /// It belongs to `capabilities` because this is the tool that exists to
    /// report EVIDENCE about the loaded snapshot before anything is dispatched,
    /// and "this key of yours does nothing" is exactly that shape of fact. It
    /// sits at RESPONSE level for the reason `configuration-snapshot-revision`
    /// does: it is about the file this server is serving from. A `.key` on
    /// `cli.zen` folded into zen's row would have nowhere to put an entry that
    /// names no backend at all, and would leave the count meaning something
    /// different in every row it appeared in.
    ///
    /// **One line per entry, keyed by KIND.** Three keys rather than one key
    /// carrying an English discriminator, on the rule `Refused.message` and
    /// `Standing.claim` already keep: a caller branches on which kind this is
    /// without reading prose. The reason a whole row cannot run is a DETAIL of
    /// the entry above it and gets its own key, so exactly one identifying line
    /// is emitted per entry and a caller can check the count against them.
    ///
    /// **The count is over the entries actually REPORTED**, never over
    /// `configuration.unimplemented`. A project shown `count: 4` beside two
    /// entries has been told "there are two here you may not see" — a masked
    /// name leaking back as a number rather than as a word, which is the leak
    /// the masking rule exists to close wearing different clothes.
    ///
    /// **Said even when it is zero**, on the rule `launch-path-truncated`
    /// already keeps: a caller that has to infer "nothing was skipped" from
    /// silence cannot tell it from a build that forgot to say, and zero is the
    /// one value a build is most likely to express as nothing at all.
    ///
    /// **It does not narrow.** `name` is not a parameter here, so a narrowed
    /// answer cannot report a narrower account by accident: the account is the
    /// SNAPSHOT's, exactly as the revision line is, and a caller narrowing to
    /// `zen` is the caller who most needs to be told that `cli.zen.declare_args`
    /// does nothing. A count that shrank when a caller narrowed would mean two
    /// things on two calls, and a caller comparing them would read a change
    /// nobody made.
    ///
    /// **In the structure the entries are a LIST**, and that is what the text's
    /// one-or-two-lines-per-entry already means: a `.backend` entry states its
    /// name and its reason on consecutive lines, and three parallel arrays keyed
    /// by kind would have lost which reason belongs to which name.
    private func unimplementedAccount(visibleTo visible: Set<String>?) -> [Answer.Entry] {
        // ADR 011 clause 10 through a side door. A masked backend is neither
        // enumerated nor offered, and an entry naming `cli.<masked>.declare_args`
        // would put its name back into an enumeration it was deliberately kept
        // out of — so an entry attributable to a masked backend is neither named
        // nor counted. Same `visibleCLIBackends()` funnel the rows came through:
        // a second resolution here could disagree with the one that decided
        // which rows exist.
        //
        // The snapshot's own order, kept rather than recomputed. It is sorted at
        // construction, so two reads of one file say the same thing in the same
        // order and a caller diffing them sees no change nobody made.
        let reported = configuration.unimplemented.filter { entry in
            guard let backend = Self.backendNamed(by: entry) else { return true }
            return visible?.contains(backend) ?? true
        }
        var accounted: [Answer] = []
        for entry in reported {
            var lines: [Answer.Entry] = []
            switch entry {
            case let .key(table, named):
                lines.append(Self.configuredPath(table, named)
                    .displayEntry("configuration-unimplemented-key"))
            case let .parsedButNotPerformed(table, named):
                lines.append(Self.configuredPath(table, named)
                    .displayEntry("configuration-unimplemented-parsed-but-not-performed"))
            case let .backend(named, because):
                lines.append(RenderedField(named, within: Bound.backendBytes)
                    .displayEntry("configuration-unimplemented-backend"))
                // The reader's own words about why the row cannot run, carried
                // across unchanged — a user told a row will not run is entitled
                // to know why. THROUGH THE RENDERER, and this is the value that
                // makes the rule load-bearing rather than tidy: it embeds the
                // executable spelling somebody wrote in a file, and blocks here
                // are separated by a blank line. Unrendered, a spelling holding
                // a newline forges fields and whole rows — a second count and a
                // backend nobody configured — in the one surface a caller uses
                // to decide what to run.
                lines.append(RenderedField(because, within: Bound.reasonBytes)
                    .displayEntry("configuration-unimplemented-backend-reason"))
            }
            accounted.append(Answer(lines))
        }
        return [.field("configuration-unimplemented-count", .count(reported.count)),
                .list("configuration-unimplemented", accounted, spacing: .line)]
    }

    /// The path a user would look up in their own file to find this key: the
    /// table it was written in and the key in it.
    ///
    /// Rendered like every other value that came out of somebody's file. A table
    /// key and a key name are both TOML keys, so neither could have carried a
    /// newline into the snapshot — but the rule here is that nothing configured
    /// travels bare except `backend-id`, which says why it is the exception, and
    /// a second exception is how the first one stops being one.
    private static func configuredPath(_ table: String, _ named: String) -> RenderedField {
        RenderedField("\(table).\(named)", within: Bound.reasonBytes)
    }

    /// The backend an entry is ABOUT, or `nil` when it is about no backend.
    ///
    /// `.backend` carries the name directly. The other two carry the TABLE they
    /// were written in, and every one the reader produces is built by
    /// concatenation — `let source = "cli.\(name)"` — so the name comes back by
    /// taking off exactly that prefix and nothing else. Lossless for any table
    /// key, including one holding a dot: `[cli."a.b"]` records `cli.a.b`, and
    /// this answers `a.b`, the row that was actually written, rather than `a`,
    /// which may be a row somebody else owns and a profile separately decided
    /// about.
    ///
    /// A table outside `cli.` names no backend — `[retention]` is a shape the
    /// format already has — so no masking decision can be about it, and it is
    /// reported under the narrowest profile there is. A profile decides which
    /// BACKENDS a project may see; it says nothing about a key in a table that
    /// names none.
    private static func backendNamed(by entry: Configuration.Unimplemented) -> String? {
        switch entry {
        case let .backend(named, _): named
        case let .key(table, _), let .parsedButNotPerformed(table, _):
            table.hasPrefix("cli.") ? String(table.dropFirst("cli.".count)) : nil
        }
    }

    // MARK: Provenance

    /// Which configuration snapshot this answer came from — an opaque word that
    /// changes when the snapshot does and not otherwise.
    ///
    /// It is what makes a row's facts checkable against each other: the
    /// admission verdicts and the frozen launch pathnames in one answer are all
    /// from this revision, and a resident server holding it keeps it until it
    /// reloads. Deliberately NOT a timestamp — an observation time is useful
    /// provenance, but the snapshot revision and the evidence basis are what
    /// carry the weight, and a clock would suggest the look expires.
    ///
    /// Derived from the snapshot's own content rather than from a counter or a
    /// process identity, so two servers holding the same configuration say the
    /// same word and a changed file says a different one.
    /// Shared with `Hands` so both tools name the same snapshot with the same
    /// word — a second derivation would be a second opinion, and two answers
    /// from one configuration disagreeing on the revision would be a lie.
    var snapshotRevision: String {
        Self.snapshotRevision(of: configuration)
    }

    /// The one derivation. `Hands` reuses this rather than inventing another.
    static func snapshotRevision(of configuration: Configuration) -> String {
        var canonical = ""
        for name in configuration.backends.keys.sorted() {
            let descriptor = configuration.backends[name]
            canonical += "cli\t\(name)\t"
                + "\(configuration.configuredExecutables[name] ?? "")\t"
                + "\(descriptor?.executable ?? "")\t"
                // The selected driver too: a file that changed which protocol a
                // row speaks is a different snapshot, and a revision that said
                // otherwise would let two servers holding different contracts
                // claim the same word.
                + "\(descriptor?.session?.driver ?? "")\t"
                // And the model mechanism, on exactly the same rule: taking a
                // model at dispatch time changes which CONTRACT a row speaks —
                // `zen` starts being refused and `zen/<model>` starts working —
                // so two files that differ there are two snapshots.
                + "\((descriptor?.modelArguments ?? []).joined(separator: "\u{1F}"))\t"
                // WHAT THE ROW ASKS THE WORKER TO DO, which this line used to
                // say nothing about at all. Reproduced against the built binary
                // 2026-08-16: two files differing only in one of the four keys
                // below each served `cw-snapshot-1-52667441b5076057` — one word
                // for four different contracts, quoted in every `status` reply
                // as the identity of the configuration that authorised the work.
                //
                // Each decides something a caller can observe, and none is a
                // question of how the file is spelled:
                //
                //   args            what the process is actually run with
                //   task_delivery   how the prompt reaches the process at all
                //   output          how the answer is read out of its bytes
                //   verdict         what counts as success in the first place
                //
                // `args` takes the SAME unit separator `model_args` does, and
                // for its own reason rather than by imitation: joined on nothing
                // or on a space, `["ab", "c"]` and `["a", "bc"]` render
                // identically, so two rows launching different commands would
                // collide — and argv is the field most likely to hold arbitrary
                // text. The other three are single values from closed sets, so
                // a tab between them is separator enough.
                + "\((descriptor?.arguments ?? []).joined(separator: "\u{1F}"))\t"
                + "\(descriptor?.taskDelivery.rawValue ?? "")\t"
                + "\(descriptor?.output.rawValue ?? "")\t"
                + "\(descriptor?.verdict.rawValue ?? "")\t"
                // WHICH AUTHORITY THE ROW RUNS UNDER, and this closed an
                // asymmetry inside this one function rather than a gap at its
                // edge. The `[provider.*]` block below already digests its
                // credential reference, and says why in its own words: two files
                // naming different credentials are two snapshots. A `[cli.*]`
                // row carries the same pair and neither half reached this line,
                // so two configurations handing a worker a DIFFERENT SECRET —
                // or the same secret under a different variable — claimed to be
                // one snapshot. Reproduced 2026-08-16 by driving the built
                // binary: both pairs served `cw-snapshot-1-5dfb87dbd6081386`.
                //
                //   credential      where cowork reads the secret from
                //   credential_env  which key the worker finds it under
                //
                // Both, and neither standing in for the other: the reader
                // refuses a half-declared pair precisely because the source name
                // and the destination name are two different facts, and a
                // derivation folding them together would undo that.
                //
                // THE REFERENCE AND NEVER THE VALUE, on the same rule and for
                // the same reason the provider line gives: this word is quoted
                // in every `status` reply, and a resolved secret in a digest is
                // a secret in a sink it may not enter (ADR 006 clause 4). The
                // reference is also what actually distinguishes two
                // configurations — a rotated key is the same file.
                + "\(descriptor.flatMap(\.credential).map { "\($0.form.rawValue):\($0.name)" } ?? "")\t"
                + "\(descriptor?.credentialEnvironmentKey ?? "")\t"
                // AND WHICH PROVIDERS THE ROW FRONTS, on exactly the rule the
                // two lines above keep: this list is what decides which secret
                // every dispatch to the row is handed, and which names are
                // dispatchable at all. A file that moved `omlx` out of the list
                // and `openai` in is a different contract in both respects, and
                // a revision that could not tell them apart would be quoted in
                // every `status` reply as the configuration that authorised the
                // work. The same unit separator `args` takes, and for its
                // reason: joined on nothing, `["ab", "c"]` and `["a", "bc"]`
                // render identically.
                + "\((descriptor?.frontedProviders ?? []).joined(separator: "\u{1F}"))\t"
                // WHETHER THIS ROW'S WORKERS OUTLIVE THE SESSION, on the same
                // rule as `verdict` and `task_delivery`: it decides something a
                // caller can observe about every dispatch to the row — whether
                // the work survives a restart, and whether a later cowork adopts
                // it — so two files differing here are two contracts.
                //
                // The ROW'S OWN answer and never the resolved one. `nil` here is
                // a row that made no choice, which is a different file from a row
                // that wrote `attached`, and the machine's own answer is digested
                // once below rather than smeared across every row.
                + "\(descriptor?.workers?.rawValue ?? "")\n"
        }
        for name in configuration.unrunnableBackends.keys.sorted() {
            canonical += "cli-rejected\t\(name)\t\(configuration.unrunnableBackends[name] ?? "")\n"
        }
        for name in configuration.providers.keys.sorted() {
            let provider = configuration.providers[name]
            // EVERY non-secret fact that changes what the row does, not just
            // where it points. This line used to be the name and the base URL
            // alone, and it was wrong in a way nothing caught: two files
            // differing only in which credential a provider names, or in which
            // dialect it speaks, or in which resource it addresses, produced
            // the SAME revision — two different contracts claiming to be one
            // snapshot, to a caller checking whether its facts are still current.
            //
            // The credential's REFERENCE and never its value: a resolved secret
            // in a digest is a secret in a sink it may not enter, and the
            // reference is what actually distinguishes two configurations.
            canonical += "endpoint\t\(name)\t\(provider?.baseURL ?? "")\t"
                + "\(provider?.dialect.rawValue ?? "")\t"
                + "\(provider?.chatPath ?? "")\t"
                + "\(provider?.modelsPath ?? "")\t"
                + "\(provider.flatMap(\.credential).map { "\($0.form.rawValue):\($0.name)" } ?? "")\t"
                // Whether the path was WRITTEN or defaulted. `Provider` folds
                // the two together at initialisation, so a row that omits its
                // path and a row spelling out that dialect's exact default
                // become indistinguishable the moment a `Provider` exists —
                // and they are two different files, because the first follows
                // whatever the default becomes and the second does not.
                + "\(configuration.declaredProviderPaths[name] ?? "")\n"
        }
        // The machine's own standing answer, once, at the end. It decides what
        // every row that made no choice does, so two files differing only in
        // `[general] workers` authorise different work — and the revision is
        // quoted in every `status` reply as the identity of the configuration
        // that authorised it.
        canonical += "general\t\(configuration.general.workers.rawValue)\n"
        return "cw-snapshot-1-" + digest(canonical)
    }

    /// FNV-1a, 64 bits, as sixteen hexadecimal digits.
    ///
    /// Written out rather than taken from `Hasher`, which is seeded per process:
    /// two servers holding the same configuration would then disagree about
    /// which snapshot they hold, which is the one thing this word is for. It is
    /// not a security claim and is not called one — a revision only has to
    /// change when the snapshot does.
    static func digest(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(format: "%016lx", hash)
    }
}
