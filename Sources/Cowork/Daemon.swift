import CoworkKit
import CoworkWire
import Darwin
import Foundation
import MCP

/// WHAT THE DAEMON SAYS BACK, once, before the protocol starts.
///
/// A connection is three things in order: the session says who it is, the daemon
/// says whether it is serving that session, and then it is MCP for as long as
/// the session lasts. The middle line exists because every way this can go wrong
/// has to have a name a person reads — a records root that is not this daemon's,
/// a configuration edit that will not load, a build the daemon is not running —
/// and none of them can be said in JSON-RPC, because at that point there is no
/// session to say it to.
enum DaemonGreeting: Codable, Sendable {
    /// Serving, with anything the session should know said plainly: a role that
    /// would not parse, a configuration file that would not load.
    case serving(notes: [String])
    /// This daemon is on its way out and is not taking new sessions. The shim
    /// waits for it to finish and starts the build the user actually installed.
    case retiring(reason: String)
    /// Not served, and why. The session prints this and stops.
    case refused(message: String, status: Int32)

    func framed() throws -> Data {
        var data = try JSONEncoder().encode(self)
        data.append(UInt8(ascii: "\n"))
        return data
    }
}

/// EVERY SESSION ATTACHED TO ONE COWORK, and the one rule that governs when it
/// may leave.
///
/// **A daemon never exits while a dispatch is live.** That is the whole of the
/// upgrade design and the only invariant here worth the name: a new build waits
/// — for an hour, if a worker runs for an hour — rather than a running worker
/// dying because somebody installed something. The alternative was swapping code
/// under live work, and this is the cost of not doing that.
actor Attachments {
    private var registries: [ObjectIdentifier: Registry] = [:]
    private(set) var retiring: String?

    func attach(_ registry: Registry) {
        registries[ObjectIdentifier(registry)] = registry
    }

    func detach(_ registry: Registry) {
        registries.removeValue(forKey: ObjectIdentifier(registry))
    }

    /// Stop taking sessions. Everything already attached keeps its worker, its
    /// conversation and its transcript.
    func retire(because reason: String) {
        if retiring == nil { retiring = reason }
    }

    /// Every dispatch every attached session is still holding — exactly the set
    /// `Registry.shutdown` would end, which is what makes "no dispatch is live"
    /// the same claim as "nothing dies if this process exits now".
    func liveDispatches() async -> Int {
        var total = 0
        for registry in registries.values { total += await registry.liveCount }
        return total
    }

    /// May this daemon leave? Only while retiring, and only with nothing live.
    func mayLeave() async -> Bool {
        guard retiring != nil else { return false }
        return await liveDispatches() == 0
    }
}

/// ONE COWORK, MANY SESSIONS.
///
/// ```
///   session ─stdio─► cowork connect ─┐
///   session ─stdio─► cowork connect ─┼─ socket ─► cowork serve   (exactly one)
///   session ─stdio─► cowork connect ─┘
/// ```
///
/// A fix installed at lunchtime used to reach nothing that was already running,
/// because a session's server was frozen at whatever the binary and the
/// configuration were when that session started. One daemon means one place to
/// fix, and a configuration re-read for every session that attaches.
func serveManySessionsOverASocket() async -> Never {
    let own = SessionIdentity.own()
    let paths = Ground.paths(in: own.environment)
    let socket = DaemonSocket(besidesConfigurationAt: paths.configuration)

    /// THE LOCK FIRST, before anything expensive and before the socket exists.
    /// Losing the race is not a failure: it means somebody else is already
    /// serving this configuration, which is exactly what the shim wanted.
    let lock: Int32
    do {
        lock = try socket.takeLock()
    } catch DaemonSocket.Refused.alreadyServed {
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("cowork: \(error)\n".utf8))
        exit(74)   // EX_IOERR
    }

    let ground: Ground
    do {
        ground = try Ground(configurationPath: paths.configuration,
                            recordsPath: paths.records)
        /// ONCE, before the first session attaches. Every one of these passes
        /// reconciles what a PREVIOUS cowork left, and one running beside a
        /// session's live launches could reclaim a tree under a running worker.
        try ground.reconcile()
    } catch let refusal as Ground.Refused {
        FileHandle.standardError.write(Data("\(refusal.message)\n".utf8))
        exit(refusal.status)
    } catch {
        FileHandle.standardError.write(Data("cowork: \(error)\n".utf8))
        exit(70)
    }

    /// The last configuration that LOADED, which is what a session gets when
    /// today's file will not. A daemon that replaced its snapshot with a broken
    /// file, or died of one, would take every attached session's backends away
    /// over an edit somebody is halfway through typing.
    let snapshot = LastGoodConfiguration()
    do {
        try await snapshot.establish(at: paths.configuration)
    } catch {
        FileHandle.standardError.write(Data("cowork: \(error)\n".utf8))
        exit(78)   // EX_CONFIG
    }

    let listener: Int32
    do {
        listener = try socket.bind()
    } catch {
        FileHandle.standardError.write(Data("cowork: \(error)\n".utf8))
        exit(74)
    }

    /// WHICH PROCESS IS SERVING, written down where anything that can reach the
    /// socket can reach the answer. It is how a person — or a test — addresses
    /// this daemon rather than every cowork on the machine, which `pkill` by
    /// name cannot do without reaching somebody else's session.
    try? Data("\(getpid())\n".utf8)
        .write(to: socket.directory.appendingPathComponent("cowork.pid"))

    /// The daemon leaves the project it happened to be started in. Its own cwd
    /// means nothing here — every session states its own — and holding a
    /// directory open would keep a worktree from being removed under it.
    _ = Darwin.chdir("/")

    let attachments = Attachments()
    let fingerprint = BuildFingerprint.own()

    /// The age sweep, once, at the same point in the daemon's life it used to
    /// run at in a session's: a machine that comes back after a fortnight off
    /// has a root full of expired transcripts and no seal coming.
    if let held = await snapshot.current(),
       let loaded = try? Configuration.read(source: held.text, project: nil) {
        let ttl = loaded.retention.ttlSeconds
        Task.detached(priority: .background) { ground.sweepExpired(olderThan: ttl) }
    }

    /// The one blocking thread in the design. `accept` waits, and it must not
    /// wait on any executor a session's work also runs on.
    let arrivals = AsyncStream<Int32> { continuation in
        let thread = Thread {
            while true {
                let connection = accept(listener, nil, nil)
                if connection < 0 {
                    if errno == EINTR { continue }
                    break
                }
                continuation.yield(connection)
            }
            continuation.finish()
        }
        thread.stackSize = 512 * 1024
        thread.start()
    }

    /// Retirement is watched rather than checked at a convenient moment: the
    /// last worker of a draining daemon may finish an hour after the session
    /// that asked it to retire hung up, and nothing else would be awake to
    /// notice.
    Task.detached {
        while true {
            try? await Task.sleep(for: .milliseconds(250))
            if await attachments.mayLeave() {
                // The socket goes first, so the shim waiting for this daemon to
                // finish sees it go rather than reconnecting to a process on its
                // way out.
                unlink(socket.socketPath.path)
                close(listener)
                close(lock)
                exit(0)
            }
        }
    }

    for await connection in arrivals {
        Task.detached {
            await serve(connection: connection, ground: ground, snapshot: snapshot,
                        attachments: attachments, fingerprint: fingerprint,
                        socket: socket, listener: listener)
        }
    }
    // The accept loop only ends when the listener is gone, which is the daemon
    // on its way out.
    while true { try? await Task.sleep(for: .seconds(3600)) }
}

/// ONE SESSION, for as long as it is attached.
private func serve(connection: Int32, ground: Ground, snapshot: LastGoodConfiguration,
                   attachments: Attachments, fingerprint: String,
                   socket: DaemonSocket, listener: Int32) async {
    func say(_ greeting: DaemonGreeting) {
        guard let framed = try? greeting.framed() else { return }
        _ = framed.withUnsafeBytes { Darwin.write(connection, $0.baseAddress, $0.count) }
    }

    let hello: ConnectionHello
    do {
        hello = try ConnectionHello.read(from: connection)
    } catch {
        close(connection)
        return
    }

    /// **A DIFFERENT BUILD MEANS THIS DAEMON IS THE OLD ONE.** The session in
    /// front of us is the binary the user actually installed, so the honest
    /// answer is to stop taking sessions and go — but only once nothing is
    /// running. The shim waits, which is the accepted cost of never swapping
    /// code under live work.
    guard hello.fingerprint == fingerprint else {
        await attachments.retire(because: "a newer cowork is installed")
        // Nothing new attaches from here on. Sessions already attached keep
        // everything they have.
        _ = Darwin.shutdown(listener, SHUT_RD)
        let live = await attachments.liveDispatches()
        say(.retiring(reason: live == 0
            ? "a newer cowork is installed and this one has nothing left to finish"
            : "a newer cowork is installed; this one is finishing \(live) dispatch"
                + (live == 1 ? "" : "es") + " before it goes"))
        close(connection)
        return
    }

    /// One daemon is one records root. A session expecting a different one is
    /// refused BY NAME rather than having its work filed somewhere it will never
    /// look for it.
    guard hello.recordsPath == ground.recordsPath else {
        say(.refused(message: "cowork is serving \(ground.recordsPath) and this session "
            + "expects \(hello.recordsPath) — one cowork is one records root",
            status: 78))
        close(connection)
        return
    }

    /// THE CONFIGURATION, RE-READ FOR THIS SESSION. An edit made since the
    /// daemon started reaches the next session to attach, which is the whole
    /// reason a daemon is worth having.
    var notes: [String] = []
    let source: ConfigurationSource
    switch await snapshot.reread() {
    case let .loaded(fresh):
        source = fresh
    case let .keptLastGood(held, because: reason):
        source = held
        // SAID, on this connection, by name. A session running under a snapshot
        // that is not what the file says is a fact it is entitled to, and the
        // silent version of this is a user editing a file and wondering why
        // nothing changed.
        notes.append("cowork: \(reason) — serving the last configuration that loaded")
    }

    let identity = SessionIdentity(processID: hello.processID,
                                   workingDirectory: hello.workingDirectory,
                                   environment: hello.environment)
    let station: Station
    do {
        station = try await Station.make(ground: ground, identity: identity, source: source)
    } catch let refusal as Ground.Refused {
        say(.refused(message: refusal.message, status: refusal.status))
        close(connection)
        return
    } catch {
        say(.refused(message: "cowork: \(error)", status: 70))
        close(connection)
        return
    }

    say(.serving(notes: notes + station.complaints))

    await attachments.attach(station.registry)
    let server = Station.makeServer()
    await station.mount(on: server)
    let transport = SocketTransport(descriptor: connection, owningDescriptor: true)
    do {
        try await server.start(transport: transport)
    } catch {
        await attachments.detach(station.registry)
        close(connection)
        return
    }

    let diagnostics = Task {
        for await event in station.diagnosticQueue {
            try? await server.log(level: LogLevel(rawValue: event.level.rawValue) ?? .info,
                                  logger: "cowork", data: loggable(event))
        }
    }

    await server.waitUntilCompleted()
    diagnostics.cancel()
    station.diagnosticRelay.queue.finish()

    /// The session hung up, so its workers go with it — exactly what a server
    /// dying with its session has always meant, and the reason no worker has to
    /// be re-adopted by anybody.
    await station.registry.shutdown()
    await attachments.detach(station.registry)
    await diagnostics.value
}

/// THE LAST CONFIGURATION THAT LOADED.
///
/// A file being edited is not a reason to take a daemon down, and it is not a
/// reason to replace a snapshot six sessions are running under either. So the
/// daemon holds the last one that parsed and hands that out when today's will
/// not load — saying so, by name, on the connection that asked.
actor LastGoodConfiguration {
    private var held: ConfigurationSource?
    private var path = ""

    enum Read {
        case loaded(ConfigurationSource)
        case keptLastGood(ConfigurationSource, because: String)
    }

    func establish(at path: String) throws {
        self.path = path
        held = try ConfigurationSource.acquire(at: path)
    }

    func current() -> ConfigurationSource? { held }

    func reread() -> Read {
        do {
            let fresh = try ConfigurationSource.acquire(at: path)
            // Parsed as well as read: a file that walks and opens but will not
            // load is exactly the edit this exists for, and finding that out at
            // `Station.make` would be finding it out after the snapshot moved.
            _ = try Configuration.read(source: fresh.text, project: nil)
            held = fresh
            return .loaded(fresh)
        } catch {
            guard let held else { return .loaded((try? ConfigurationSource.acquire(at: path))!) }
            return .keptLastGood(held, because: "\(path): \(error)")
        }
    }
}
