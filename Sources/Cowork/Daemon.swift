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
    /// **A SESSION OF ITS OWN, BEFORE ANYTHING ELSE.** The daemon is started by
    /// whichever shim happened to look first, and without this it inherits that
    /// shim's process group and controlling terminal — so closing that one
    /// terminal sends SIGHUP to the cowork serving every session on the machine,
    /// and takes all of their workers with it. `setsid` is what makes "outlives
    /// the client that started it" true rather than intended.
    _ = setsid()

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
    /// The workers a PREVIOUS cowork detached and this one has taken over. They
    /// are taken on below, once the drain exists to hold them — see the call to
    /// `ground.adopt`.
    let adoptable: [Ownership.Adoptable]
    do {
        ground = try Ground(configurationPath: paths.configuration,
                            recordsPath: paths.records)
        /// ONCE, before the first session attaches. Every one of these passes
        /// reconciles what a PREVIOUS cowork left, and one running beside a
        /// session's live launches could reclaim a tree under a running worker.
        adoptable = try ground.reconcile()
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
    /// EVERY ATTACHED SESSION'S LIVE WORK, held by this process rather than by
    /// whichever connection happened to start it. A session that hangs up keeps
    /// its registry; one that reconnects finds it again. See `SessionRegistries`.
    let sessions = SessionRegistries()

    /// THE WORKERS THIS DAEMON INHERITED, taken on before the first session may
    /// attach and before the retirement watch below can run.
    ///
    /// The order is the whole of it. `mayLeave` is false until something retires
    /// this daemon, so nothing can exit in this window — but the adopted
    /// registry is attached inside this call, and doing it here rather than on
    /// the first connection means a daemon that is asked to retire before
    /// anybody connects still counts the worker it adopted. A daemon that
    /// retired out from under an inherited worker would be killing work that had
    /// just survived one death.
    /// Redacted with the credentials THIS daemon can resolve, from the file
    /// beside the configuration it just established and its own environment:
    /// no session has attached yet, and the transcript is sealed here.
    await ground.adopt(adoptable, credentials: ResolvedCredentials(
        launch: EnvironmentCredentials(),
        file: (await snapshot.current()).map { CredentialFile(besides: $0) }),
        attachedTo: attachments)
    /// This build, by the path the kernel reports for it — after the `chdir`
    /// above, `argv[0]` may no longer resolve, and a fingerprint of nothing
    /// matches nobody.
    let ownExecutable = BuildFingerprint.ownExecutable()
    let fingerprint = BuildFingerprint.of(ownExecutable)
    let tenancy = SocketTenancy(socket: socket, listener: listener, lock: lock)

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
        Task { await tenancy.accept(into: continuation) }
    }

    /// Retirement is watched rather than checked at a convenient moment: the
    /// last worker of a draining daemon may finish an hour after the session
    /// that asked it to retire hung up, and nothing else would be awake to
    /// notice.
    Task.detached {
        while true {
            try? await Task.sleep(for: .milliseconds(250))
            /// The registries of sessions that have hung up AND drained, on the
            /// same tick. Nothing else would ever notice: the connection that
            /// would have observed the last worker finish left an hour ago, and
            /// without this the daemon holds one registry per session it has
            /// ever served for as long as it lives.
            await sessions.reapDrained(attachedTo: attachments)
            // A daemon whose socket path went missing under it — a predecessor
            // that unlinked by name on its way out — binds it again, so the
            // next shim finds this daemon rather than starting a second one.
            await tenancy.keepReachable()
            if await attachments.mayLeave() {
                await tenancy.leave()
            }
        }
    }

    /// **THE OPERATOR'S STOP, AND IT MUST NOT ORPHAN.**
    ///
    /// A bare `SIGTERM` kills this process outright with no Swift running, so
    /// until this handler existed a daemon stopped by hand left every worker it
    /// held alive with a record still reading `running` — reconciled minutes or
    /// hours later by whichever cowork next swept the root, as owner loss. That
    /// was never a decision anybody made: `cancelled.shutdown` on a daemon
    /// departure was only ever being written by the per-connection hangup, which
    /// is the defect this change removes. Taking the hangup away without this
    /// would leave the daemon with no honest departure at all.
    ///
    /// Every registry drains through its own `shutdown`, so each ending is
    /// claimed and made DURABLE before any worker is signalled (ADR 018 clause
    /// 7) — a caller reads cowork's own ending rather than the failure cowork's
    /// signal would otherwise have produced.
    ///
    /// `SIGTERM` alone, and no new lifecycle beside it. The retire path
    /// (`mayLeave`) is untouched and remains the graceful departure: it waits
    /// for the work. This one is the stop that does not wait, and its whole job
    /// is to leave nothing running behind it.
    signal(SIGTERM, SIG_IGN)
    let stopping = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
    stopping.setEventHandler {
        Task.detached {
            // The socket goes FIRST, so a shim that reconnects while the drain
            // runs finds nothing rather than attaching to a process on its way
            // out — unless it was already let go at retirement, in which case
            // the path is a successor's and not this daemon's to touch.
            await tenancy.release()
            await sessions.shutdownEverything()
            await ground.adopted.shutdown()
            exit(0)
        }
    }
    stopping.resume()

    for await connection in arrivals {
        Task.detached {
            await serve(connection: connection, ground: ground, snapshot: snapshot,
                        attachments: attachments, sessions: sessions, fingerprint: fingerprint,
                        ownExecutable: ownExecutable, tenancy: tenancy,
                        socket: socket, listener: listener)
        }
    }
    // The accept loop only ends when the listener is gone, which is the daemon
    // on its way out.
    while true { try? await Task.sleep(for: .seconds(3600)) }
}

/// ONE SESSION, for as long as it is attached.
private func serve(connection: Int32, ground: Ground, snapshot: LastGoodConfiguration,
                   attachments: Attachments, sessions: SessionRegistries, fingerprint: String,
                   ownExecutable: URL, tenancy: SocketTenancy,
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

    /// RETIRING IS ASKED FIRST, before this session's build is even looked at.
    /// A daemon that went on serving same-build sessions while draining would
    /// extend its own drain indefinitely — every new session's work is another
    /// dispatch the new build has to wait for — and the whole point of retiring
    /// is that it ends.
    if let reason = await attachments.retiring {
        say(.retiring(reason: reason))
        close(connection)
        return
    }

    /// **A DIFFERENT BUILD MEANS THIS DAEMON IS THE OLD ONE.** The session in
    /// front of us is the binary the user actually installed, so the honest
    /// answer is to stop taking sessions and go — but only once nothing is
    /// running. The shim waits, which is the accepted cost of never swapping
    /// code under live work.
    guard hello.fingerprint == fingerprint else {
        // A DIFFERENT BUILD. Only one of those is a new install: the one now
        // sitting at this daemon's own path. Any other — a debug build run from
        // a worktree against the machine's configuration — is a stray, and it
        // is refused by name rather than allowed to retire the daemon every
        // other session on the machine is using. Measured 2026-09-03: two such
        // strays retired the installed daemon under three hour-long workers.
        guard hello.executablePath == ownExecutable.path else {
            say(.refused(message: "cowork: this session is a different build "
                + "(\(hello.executablePath ?? "unknown path")) from the cowork serving "
                + "this machine (\(ownExecutable.path)). Install it, or run it against "
                + "a configuration of its own.", status: 78))
            close(connection)
            return
        }
        await attachments.retire(because: "a newer cowork is installed")
        // THE SOCKET IS LET GO NOW, not when the last worker finishes. The
        // shim that just connected starts the new build the moment the path
        // is gone, and this daemon drains its workers off-socket. Before this,
        // a retiring daemon held the socket for as long as its longest worker,
        // refusing every session on the machine meanwhile.
        await tenancy.release()
        // Nothing new attaches from here on — enforced by the check at the top
        // of this function rather than by closing the listener, because a
        // session that reaches the socket deserves to be TOLD the daemon is
        // going rather than meeting a refused connection it cannot explain.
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
        guard let held else {
            say(.refused(message: "cowork: \(reason)", status: 78))
            close(connection)
            return
        }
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
        station = try await Station.make(ground: ground, identity: identity, source: source,
                                         sessions: sessions, attachments: attachments)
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

    // Attaching to the drain is the STORE's now, done when a session's registry
    // is made rather than when a connection arrives — a session's second
    // connection must not attach a registry that is already attached, and its
    // first hangup must not detach one that is still holding a worker.
    let server = Station.makeServer()
    await station.mount(on: server)
    let transport = SocketTransport(descriptor: connection, owningDescriptor: true)
    do {
        try await server.start(transport: transport)
    } catch {
        await sessions.release(station.lineage.root, attachedTo: attachments)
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

    /// **THE SESSION HUNG UP, AND ITS WORKERS STAY.**
    ///
    /// This is where three lanes lost forty-five minutes of work on 2026-09-03.
    /// The line that stood here shut the registry down — ending every worker
    /// this session had started — because that is what a cowork server dying
    /// with its session has always meant. It stopped being true when the daemon
    /// landed: the process is still running, still holding the pipes, and a
    /// `/mcp reconnect` is a hangup followed by a new connection from the same
    /// place. Ending the workers on hangup is the one thing the daemon was
    /// built to make unnecessary, and it was doing it anyway.
    ///
    /// So the connection lets go and nothing else happens. The registry, its
    /// guardians, its waiters and its live slots stay with the SESSION, still
    /// attached to the drain — so a worker orphaned by a hangup goes on
    /// counting, and a daemon asked to retire still waits for it. It is dropped
    /// when it has drained and nobody holds it, or ended outright when the
    /// daemon itself leaves.
    await sessions.release(station.lineage.root, attachedTo: attachments)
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
        case keptLastGood(ConfigurationSource?, because: String)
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
            // Nothing good has ever been held — the daemon refuses to start
            // without one — so this is unreachable in the daemon. It is written
            // as an answer rather than a crash because a `!` here would turn a
            // situation nobody has met into the one thing a daemon may never do.
            guard let held else { return .keptLastGood(nil, because: "\(path): \(error)") }
            return .keptLastGood(held, because: "\(path): \(error)")
        }
    }
}

/// WHO HOLDS THE SOCKET, and the one place it is let go.
///
/// Three things used to touch the socket path — the retirement watcher, the
/// SIGTERM handler, and the bind at start-up — and none of them knew about the
/// others. That is how a retiring daemon came to unlink, on its way out hours
/// later, a path that by then belonged to its successor. Every touch goes
/// through here, and a path this daemon has released is never touched again.
actor SocketTenancy {
    private let socket: DaemonSocket
    private var listener: Int32
    private let lock: Int32
    private var continuation: AsyncStream<Int32>.Continuation?
    /// Once true, the path and the lock are somebody else's.
    private(set) var released = false

    init(socket: DaemonSocket, listener: Int32, lock: Int32) {
        self.socket = socket
        self.listener = listener
        self.lock = lock
    }

    /// Feed every connection on the current listener — and on any listener
    /// bound later by `keepReachable` — into one stream.
    func accept(into continuation: AsyncStream<Int32>.Continuation) {
        self.continuation = continuation
        acceptOn(listener)
    }

    private func acceptOn(_ listener: Int32) {
        guard let continuation else { return }
        let thread = Thread {
            while true {
                let connection = Darwin.accept(listener, nil, nil)
                if connection < 0 {
                    if errno == EINTR { continue }
                    break
                }
                continuation.yield(connection)
            }
            // The stream is NOT finished here: a listener whose path was
            // released is dead, but a rebound one may be feeding the same
            // stream, and the serve loop must outlive any single listener.
        }
        thread.stackSize = 512 * 1024
        thread.start()
    }

    /// Let go of the path and the lock, once, so a successor can take both
    /// now. The listener stays open and simply never hears another connect;
    /// closing it from another thread does not reliably wake `accept`.
    func release() {
        guard !released else { return }
        released = true
        unlink(socket.socketPath.path)
        close(lock)
    }

    /// The path is this daemon's until released; if it has gone missing —
    /// a predecessor unlinked it by name on its way out — bind it again.
    /// A path that exists but is not ours is left alone: somebody else is
    /// serving on it, and two daemons fighting over one path is worse than
    /// one daemon unreachable.
    func keepReachable() {
        guard !released else { return }
        var status = stat()
        guard stat(socket.socketPath.path, &status) != 0, errno == ENOENT else { return }
        guard let rebound = try? socket.bind() else { return }
        listener = rebound
        acceptOn(rebound)
    }

    /// The end. The path is unlinked only if it is still ours.
    func leave() -> Never {
        if !released { unlink(socket.socketPath.path) }
        close(listener)
        close(lock)
        exit(0)
    }
}
