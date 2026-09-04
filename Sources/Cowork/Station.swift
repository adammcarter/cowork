import CoworkKit
import CoworkWire
import Foundation
import MCP

/// WHO a connection is, in the terms every record already carries.
///
/// Until the daemon there was nothing to carry: the server WAS the session, so
/// `getpid()`, `FileManager.currentDirectoryPath` and
/// `ProcessInfo.processInfo.environment` were the session's own and every record
/// was stamped from them without anybody naming the assumption.
///
/// One daemon serving many sessions breaks that silently and in the worst way —
/// every record would say it came from the daemon, `dispatch_list scope: session`
/// would stop separating anybody, and nothing would look wrong. So the identity
/// is a VALUE now, carried from the shim that holds the session's stdio, and the
/// daemon stamps a record with the shim's and never with its own.
struct SessionIdentity: Sendable, Codable, Equatable {
    /// The process whose parents are walked for a launcher and a terminal — the
    /// shim, which is the client's child, and never the daemon.
    let processID: pid_t
    /// The project this session was started in. A client starts one cowork per
    /// project and the project directory is that client's cwd.
    let workingDirectory: String
    /// The session's whole launch environment. It decides the lineage, the
    /// tmux pane, the agent session, `env:NAME` credentials and the worker's
    /// own environment — all of which are the session's facts and none of
    /// which the daemon has.
    let environment: [String: String]

    /// This process's own identity — what a direct stdio cowork serves under,
    /// and what a shim reports to the daemon.
    static func own() -> SessionIdentity {
        SessionIdentity(
            processID: getpid(),
            workingDirectory: URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .resolvingSymlinksInPath().path,
            environment: ProcessInfo.processInfo.environment)
    }
}

/// ONE CONNECTION'S COWORK: its configuration snapshot, its identity, its live
/// dispatches, and everything that answers a tool through them.
///
/// A station is built per connection and thrown away when that connection ends.
/// Two sessions attached to one daemon hold two stations, so:
///
/// ```
///   configuration   re-read from disk per connection — an edit reaches the
///                   next session without anybody restarting a daemon
///   identity        the SHIM's pid, cwd and environment, so a record says
///                   which session made it
///   registry        this SESSION'S live dispatches, and the one part of a
///                   station that outlives the connection. a hangup is not an
///                   ending under a daemon — the process is still here — so
///                   the registry is found by lineage root and handed back to
///                   the same session when it reconnects. see
///                   `SessionRegistries`
///   roles           read under this session's project root
/// ```
///
/// A reused registry is RE-POINTED rather than rebuilt: `serveTurnsWith` takes
/// this connection's dispatcher and `diagnose` this connection's relay, both of
/// which are per-connection and must be, because the diagnostic level a client
/// set is that client's and its turns launch under its own snapshot.
struct Station: Sendable {
    let ground: Ground
    let identity: SessionIdentity
    let source: ConfigurationSource
    let configuration: Configuration
    let projectRoot: String
    let launchEnvironment: EnvironmentCredentials
    let credentialFile: CredentialFile
    let providerCredentials: ResolvedCredentials
    let lineage: Lineage
    let registry: Registry
    let dispatcher: Dispatcher
    let status: Status
    let listing: Listing
    let pages: OutputPages
    let transcripts: TranscriptResources
    let capabilities: Capabilities
    let catalogue: Catalogue
    let hands: Hands
    let roles: RoleSnapshot
    let diagnosticGate: DiagnosticGate
    let diagnosticRelay: DiagnosticRelay
    let diagnosticQueue: AsyncStream<DiagnosticEvent>

    /// Anything this station could not do and had to say by name, on its own
    /// connection: a role that would not parse, a configuration edit that will
    /// not load. It is prose for the session, never a reason to stop serving
    /// anybody else.
    let complaints: [String]

    /// Build one station for one session.
    ///
    /// **A refusal is thrown, never exited.** A direct stdio cowork turns it
    /// straight back into the exit status it always had; a daemon says it on the
    /// connection that caused it and goes on serving every other session.
    /// `sessions` is the daemon's per-session registry store, or `nil` for a
    /// process that IS one session — a direct `cowork stdio`, which holds its
    /// registry for exactly as long as it lives and shuts it down when it goes.
    /// Nothing about that path changes: the process really does die with its
    /// client, so its workers really do have to go with it.
    static func make(ground: Ground, identity: SessionIdentity,
                     source: ConfigurationSource,
                     sessions: SessionRegistries? = nil,
                     attachments: Attachments? = nil) async throws(Ground.Refused) -> Station {
        var complaints: [String] = []

        /// The PROJECT this session was started in, and its own `cowork.toml`.
        ///
        /// `EX_CONFIG` beside every other configuration refusal: an unusable
        /// project file costs this project its backends (ADR 004 clause 6), and
        /// cowork never responds by ignoring the file and serving the broader
        /// set the user's global configuration holds.
        let projectRoot = identity.workingDirectory
        let projectFile: ProjectFile?
        do {
            projectFile = try ProjectConfiguration.read(projectRoot: projectRoot)
        } catch {
            throw Ground.Refused(message: "cowork: \(error)", status: 78)
        }

        /// The project's selection is JOINED here rather than defaulted away.
        /// Every masking rule in CoworkKit reads `configuration.selection`, so
        /// this argument is what makes `capabilities`, `catalogue`, `hands` and
        /// `dispatch` answer through what this project was actually granted.
        let configuration: Configuration
        do {
            configuration = try Configuration.read(source: source.text, project: projectFile)
        } catch {
            throw Ground.Refused(message: "cowork: \(source.path): \(error)", status: 78)
        }

        /// The credential file beside that configuration, and the start-up look
        /// at it. **Preflight runs only when the file could actually answer**
        /// (ADR 032 clause 13) — iff at least one loaded `env:NAME` reference
        /// returns absent from THIS SESSION'S launch environment.
        let launchEnvironment = EnvironmentCredentials(environment: identity.environment)
        let credentialFile = CredentialFile(besides: source)
        if configuration.providers.values.compactMap(\.credential)
            .contains(where: { launchEnvironment.supplied($0) == nil }) {
            do {
                try credentialFile.establish()
            } catch {
                throw Ground.Refused(message: "cowork: \(error.message)", status: 78)
            }
        }

        /// Derived once for this connection, before it can admit any dispatch,
        /// and derived from the SESSION'S environment. A caller's request never
        /// supplies attribution; only the session that is about to be served can
        /// carry forward the host marks it actually received. This is what
        /// `dispatch_list scope: session` filters on, so a daemon deriving it
        /// from its own environment would put every session in one bucket.
        let lineage = Lineage.derived(from: identity.environment)

        /// The sealed ceiling and the age reach the registry because the
        /// registry is what seals. They come from the same snapshot every tool
        /// is served from (ADR 005 clause 2) — this connection's snapshot, so a
        /// session that connected after a configuration edit runs under the
        /// bounds it was told about.
        ///
        /// **Under a daemon it is the SESSION'S registry rather than this
        /// connection's**, found by the lineage root above. A session that hung
        /// up and came back finds the registry holding its own live guardians,
        /// its own waiters and its own live slots — which is what lets it list,
        /// wait on and cancel the work it started before the reconnect. See
        /// `SessionRegistries`. A direct stdio cowork passes no store and gets
        /// one of its own, exactly as it always has.
        let building = {
            Registry(records: ground.records, owner: ground.ownership.epoch,
                     outputRoot: ground.expiryRoot,
                     sealedCeiling: configuration.retention.sealedBytesTotal,
                     sealedAge: configuration.retention.ttlSeconds,
                     teardown: ground.teardownRunner)
        }
        let registry: Registry
        if let sessions, let attachments {
            registry = await sessions.take(lineage.root, attachedTo: attachments,
                                           making: building)
        } else {
            registry = building()
        }
        /// THE ORIGIN SEAM, and the whole reason it was already injectable.
        ///
        /// `originProcessID` is the SHIM'S pid: the existing launcher walk runs
        /// unchanged and simply starts from a different row, so
        /// `origin-launcher-command-display` and `origin-terminal-display` name
        /// the client that started this session rather than the daemon's own
        /// ancestors. `originEnvironment` and `originWorkingDirectory` are the
        /// session's for the same reason.
        let dispatcher = Dispatcher(
            configuration: configuration, registry: registry,
            control: RealProcessControl(),
            credentials: ResolvedCredentials(launch: launchEnvironment, file: credentialFile),
            workspaceRoot: ground.workspaceRoot,
            discovery: RealProcessDiscovery(),
            originProcessID: identity.processID,
            originEnvironment: identity.environment,
            originWorkingDirectory: identity.workingDirectory,
            lineage: lineage)
        await registry.serveTurnsWith(dispatcher)

        let globalRoles = Roles.global(besides: source)
        let projectRoles = Roles.projectRoles(root: projectRoot,
                                              trusted: configuration.trustedRoleProjects)
            .map { Roles.read(directory: $0, origin: .project) } ?? .empty
        let roles = globalRoles.joined(with: projectRoles)
        /// A role that is NOT being served is SAID, on the way up. It cannot
        /// refuse service — one bad template must not cost a user every backend
        /// they have — but it cannot be silent either.
        for rejection in roles.rejected { complaints.append("cowork: \(rejection.line)") }

        let queue = AsyncStream.makeStream(of: DiagnosticEvent.self,
                                           bufferingPolicy: .bufferingNewest(1024))
        let gate = DiagnosticGate()
        let relay = DiagnosticRelay(gate: gate, queue: queue.continuation)
        await registry.diagnose(with: relay)

        return Station(
            ground: ground, identity: identity, source: source,
            configuration: configuration, projectRoot: projectRoot,
            launchEnvironment: launchEnvironment, credentialFile: credentialFile,
            providerCredentials: ResolvedCredentials(launch: launchEnvironment,
                                                     file: credentialFile),
            lineage: lineage, registry: registry, dispatcher: dispatcher,
            status: Status(records: ground.records, owner: ground.ownership.epoch,
                           liveMirror: FileSystemLiveMirrorReader(records: ground.records),
                           // WHAT THE WORKER SAID AND WHAT IT IS WAITING TO BE
                           // TOLD, from the same store the records are in. It is
                           // supplied here and only here, so every tool that
                           // renders through `Status` carries it and none had to
                           // be taught separately.
                           workerJournal: FileSystemWorkerJournalReader(
                               records: ground.records)),
            listing: Listing(records: ground.records, owner: ground.ownership.epoch),
            pages: OutputPages(records: ground.records, root: ground.expiryRoot),
            transcripts: TranscriptResources(
                records: ground.records,
                pages: OutputPages(records: ground.records, root: ground.expiryRoot)),
            capabilities: Capabilities(configuration: configuration, lookingAt: source),
            catalogue: Catalogue(configuration: configuration),
            hands: Hands(configuration: configuration, dispatcher: dispatcher,
                         registry: registry),
            roles: roles, diagnosticGate: gate, diagnosticRelay: relay,
            diagnosticQueue: queue.stream, complaints: complaints)
    }

    /// WHAT THIS SERVER OFFERS, and what it deliberately does not.
    ///
    /// `resources` is declared with BOTH notification flags explicitly false
    /// rather than absent, because each is a decision somebody made:
    ///
    /// ```
    ///   subscribe    there is nothing to report. a transcript is not readable
    ///                until it seals, and a sealed generation never changes
    ///                again — so a subscription could only ever fire once,
    ///                saying a thing the read already says.
    ///   listChanged  one notification per worker ending AND per reclaim. on a
    ///                machine running six lanes that is a firehose, and it buys
    ///                a client a re-listing it did not ask for.
    /// ```
    static func makeServer() -> Server {
        Server(name: "cowork", version: coworkReleaseVersion,
               capabilities: .init(logging: .init(),
                                   resources: .init(subscribe: false, listChanged: false),
                                   tools: .init()))
    }
}

/// The client's floor, and the queue between cowork's own turns and the wire.
///
/// ```
///   say()      synchronous, called from inside the registry's turn,
///              gated, and does not wait for anybody
///   the task   the only thing that awaits the transport
/// ```
///
/// `Registry.claim` and `Registry.registerSpawn` both read, check and install as
/// one step and say in as many words that nothing there may suspend. A sink that
/// awaited `server.log` would put a client's stdout reader between a worker's
/// ending and the record of it.
///
/// **Bounded, and it drops rather than grows.** What is dropped is a log line
/// and never a record: everything a diagnostic reports is already durable, and
/// the diagnostic is the pointer rather than the fact. Per CONNECTION, because
/// the level a client set is that client's and a daemon must not send one
/// session's debug lines to another.
final class DiagnosticRelay: DiagnosticSink {
    let gate: DiagnosticGate
    let queue: AsyncStream<DiagnosticEvent>.Continuation

    init(gate: DiagnosticGate, queue: AsyncStream<DiagnosticEvent>.Continuation) {
        self.gate = gate
        self.queue = queue
    }

    /// Gated HERE, on the way in, against the level the client holds right now.
    /// A gate applied at the far end would have cowork queue every debug line a
    /// client asked never to see, and then throw them away one at a time.
    func say(_ event: DiagnosticEvent) {
        guard gate.admits(event) else { return }
        queue.yield(event)
    }
}
