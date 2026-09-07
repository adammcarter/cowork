import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Foundation

/// ONE COWORK, MANY SESSIONS.
///
/// ```
///   session ──► connect ─┐
///   session ──► connect ─┼──► the daemon   (exactly one per configuration)
///   session ──► connect ─┘
/// ```
///
/// A fix installed at lunchtime used to reach nothing that was already running,
/// because a session's server was frozen at whatever the binary and the
/// configuration were when that session started. One daemon means one place to
/// fix, a configuration re-read for every session that attaches, and work that
/// belongs to the session rather than to the pipe it was asked for on.
///
/// Every seam it touches is a protocol, so every rule below is provable without
/// a socket, a shim or a second process: the lock, the detach, the stop signal,
/// where sessions arrive from, the clock, the configuration and the launcher.
public struct Daemon: Sendable {
  /// Everything this daemon owes an ending to. Public because it is what a
  /// person — and a test — reads to know what the daemon is holding.
  public let attachments: Attachments

  private let configurationPath: String
  private let recordsPath: String
  private let build: String
  private let executablePath: String
  private let locking: any Locking
  private let detaching: any Detaching
  private let signals: any SignalWatching
  private let accepting: any Accepting
  private let clock: any Clock<Duration>
  private let wall: any WallClock
  private let lastGood: LastGood
  private let records: any RecordStoring
  private let launchers: any LauncherMaking
  private let credentialFile: any CredentialSource
  /// How long an ended dispatch is kept before the age sweep takes it.
  private let keeping: Duration
  /// How often the retirement watch looks. It has to be a watch rather than a
  /// check at a convenient moment: the last worker of a draining daemon may
  /// finish an hour after the session that retired it hung up, and nothing else
  /// would be awake to notice.
  private let watchingEvery: Duration

  public init(
    configurationPath: String,
    recordsPath: String,
    build: String,
    executablePath: String,
    locking: any Locking,
    detaching: any Detaching,
    signals: any SignalWatching,
    accepting: any Accepting,
    configuration: any ConfigurationReading,
    records: any RecordStoring,
    launchers: any LauncherMaking,
    credentialFile: any CredentialSource,
    clock: any Clock<Duration> = ContinuousClock(),
    wall: any WallClock = SystemClock(),
    keeping: Duration = .seconds(14 * 24 * 60 * 60),
    watchingEvery: Duration = .milliseconds(250),
  ) {
    attachments = Attachments()
    self.configurationPath = configurationPath
    self.recordsPath = recordsPath
    self.build = build
    self.executablePath = executablePath
    self.locking = locking
    self.detaching = detaching
    self.signals = signals
    self.accepting = accepting
    self.clock = clock
    self.wall = wall
    lastGood = LastGood(reading: configuration)
    self.records = records
    self.launchers = launchers
    self.credentialFile = credentialFile
    self.keeping = keeping
    self.watchingEvery = watchingEvery
  }

  /// The whole life of the daemon. Returns when it has gone, and says why.
  public func run() async -> Departure {
    let paths = DaemonPaths(configuration: configurationPath)
    /// THE LOCK FIRST, before anything expensive and before anything a second
    /// cowork would have to undo. Losing the race is not a failure: it means
    /// somebody else is already serving this configuration, which is exactly
    /// what whoever started this one wanted.
    let held: any LockHolding
    do {
      held = try await locking.take(for: configurationPath)
    } catch let refusal {
      if case .alreadyServed = refusal {
        return .alreadyServed
      }
      return .refused(message: refusal.description, status: 74)
    }

    /// Only now, because a cowork that lost the race must never leave a note
    /// behind claiming to be the one serving.
    do {
      _ = try await detaching.detach(recordingServingProcessAt: paths.servingProcess)
    } catch let refusal {
      await held.release()
      return .refused(message: refusal.description, status: 74)
    }

    do {
      try await lastGood.establish()
    } catch let fault {
      await held.release()
      return .refused(message: "cowork: \(fault.description)", status: 78)
    }

    await inherit()
    await sweepByAge()

    let departure = await serve()
    await held.release()
    return departure
  }

  /// THE WORKERS THIS DAEMON INHERITED.
  ///
  /// It holds the lock, so nothing else is serving this records root — which
  /// makes every record that still reads running the work of a cowork that is
  /// gone, and this one's to finish. Taken on BEFORE the first session may
  /// attach and before the retirement watch can run, so a daemon asked to
  /// retire before anybody connects still counts the worker it adopted. A
  /// daemon that retired out from under an inherited worker would be killing
  /// work that had just survived one death.
  private func inherit() async {
    guard let running = try? await records.running() else { return }
    for record in running {
      await attachments.take(HeldDispatch(id: record.id, session: record.origin.session))
    }
  }

  /// ONCE, at startup, at the same point in the daemon's life this used to run
  /// at in a session's: a machine that comes back after a fortnight off has a
  /// root full of expired transcripts and no seal coming. Once per session
  /// would be a sweep running beside somebody's live launches.
  private func sweepByAge() async {
    let now = await wall.date
    let seconds = keeping.inSeconds
    guard let all = try? await records.list() else { return }
    for record in all {
      guard let ending = record.ending, now.timeIntervalSince(ending.at) > seconds else { continue }
      try? await records.remove(record.id)
    }
  }

  /// Serving, until something takes the daemon away. Three things run at once
  /// and the first to answer decides how it went.
  private func serve() async -> Departure {
    let (departures, saying) = AsyncStream<Departure>.makeStream()

    let stopping = Task {
      for await _ in await signals.stops() {
        /// What the sessions reach goes FIRST, so a session that connects
        /// while the drain runs finds nothing rather than attaching to a
        /// daemon on its way out.
        await accepting.release()
        await saying.yield(drain(because: "cowork was stopped"))
        break
      }
    }
    let watching = Task {
      while !Task.isCancelled {
        try? await clock.sleep(for: watchingEvery)
        await reapEnded()
        guard await attachments.mayLeave else { continue }
        await saying.yield(.retired(attachments.retiring ?? "asked to"))
        break
      }
    }
    let serving = Task {
      for await connection in await accepting.arrivals() {
        /// Every session on its own task, so a connection that never says who
        /// it is holds up nobody else.
        Task { await serve(connection) }
      }
    }

    var departure = Departure.stopped
    for await first in departures {
      departure = first
      break
    }
    stopping.cancel()
    watching.cancel()
    serving.cancel()
    return departure
  }

  /// The dispatches whose records have since ended, let go on the same tick.
  ///
  /// Nothing else would ever notice an INHERITED worker finishing: this daemon
  /// holds its record and no handle, and the connection that would have
  /// watched it left with a cowork that is gone. Without this the daemon waits
  /// forever for a worker that finished an hour ago.
  private func reapEnded() async {
    guard let all = try? await records.list() else { return }
    let ended = Set(all.filter { $0.ending != nil }.map(\.id))
    for dispatch in await attachments.everything
      where dispatch.handle == nil && ended.contains(dispatch.id)
    {
      await attachments.finished(dispatch.id)
    }
  }

  /// ONE SESSION, for as long as it is attached.
  private func serve(_ connection: any SessionConnection) async {
    guard let hello = try? await connection.hello() else {
      await connection.close()
      return
    }
    /// RETIRING IS ASKED FIRST, before this session's build is even looked at.
    /// A daemon that went on serving same-build sessions while draining would
    /// extend its own drain indefinitely — every new session's work is another
    /// dispatch the new build has to wait for — and the whole point of
    /// retiring is that it ends.
    if let reason = await attachments.retiring {
      await connection.say(.retiring(reason: reason))
      await connection.close()
      return
    }
    guard hello.build == build else {
      await meetADifferentBuild(hello, on: connection)
      return
    }
    /// One daemon is one records root. A session expecting a different one is
    /// refused BY NAME rather than having its work filed somewhere it will
    /// never look for it.
    guard hello.recordsPath == recordsPath else {
      await connection.say(.refused(
        message: "cowork is serving \(recordsPath) and this session expects "
          + "\(hello.recordsPath) — one cowork is one records root.",
        status: 78,
      ))
      await connection.close()
      return
    }
    await attend(hello, on: connection)
  }

  /// Admitted. From here the session is served under today's configuration —
  /// or under the last one that loaded, said plainly.
  private func attend(_ hello: SessionHello, on connection: any SessionConnection) async {
    var notes: [String] = []
    let source: any ConfigurationDescribing
    switch await lastGood.reread() {
    case let .loaded(fresh):
      source = fresh
    case let .keptLastGood(held, because: reason):
      guard let held else {
        await connection.say(.refused(message: "cowork: \(reason)", status: 78))
        await connection.close()
        return
      }
      source = held
      /// SAID, on this connection, by name. A session running under a snapshot
      /// that is not what the file says is a fact it is entitled to, and the
      /// silent version of this is somebody editing a file and wondering why
      /// nothing changed.
      notes.append("cowork: \(reason) — serving the last configuration that loaded.")
    }

    await attachments.attach(hello)
    let session = hello.origin.session
    await connection.say(.serving(
      notes: notes, resuming: attachments.live(for: session),
    ))

    let launcher = await launchers.launcher(
      for: source, credentials: credentials(for: hello),
    )
    for await ask in await connection.asks() {
      await answer(ask, from: hello, through: launcher)
    }
    /// **THE SESSION HUNG UP, AND ITS WORKERS STAY.** The process is still
    /// running, still holding the pipes, and a reconnect is a hang-up followed
    /// by a new connection from the same place. Ending the work on hang-up is
    /// the one thing the daemon was built to make unnecessary.
    await connection.close()
  }

  /// **A DIFFERENT BUILD MEANS THIS DAEMON IS THE OLD ONE** — but only one
  /// different build is a new install: the one now sitting at this daemon's own
  /// path. Any other is a stray, and is refused by name rather than allowed to
  /// retire the daemon every other session on the machine is using. Measured
  /// 2026-09-03: two such strays retired the installed daemon under three
  /// hour-long workers.
  private func meetADifferentBuild(
    _ hello: SessionHello, on connection: any SessionConnection,
  ) async {
    guard hello.executablePath == executablePath else {
      await connection.say(.refused(
        message: "cowork: this session is a different build "
          + "(\(hello.executablePath ?? "an unknown path")) from the cowork serving this "
          + "machine (\(executablePath)). Install it, or run it against a configuration "
          + "of its own.",
        status: 78,
      ))
      await connection.close()
      return
    }
    await attachments.retire(because: "a newer cowork is installed")
    /// LET GO NOW, not when the last worker finishes. Whoever just connected
    /// starts the new build the moment the way in is free, and this daemon
    /// drains off to one side. Before this, a retiring daemon held the way in
    /// for as long as its longest worker and refused everybody meanwhile.
    await accepting.release()
    let live = await attachments.liveCount
    await connection.say(.retiring(reason: live == 0
        ? "a newer cowork is installed and this one has nothing left to finish"
        : "a newer cowork is installed; this one is finishing \(live) dispatch"
        + (live == 1 ? "" : "es") + " before it goes"))
    await connection.close()
  }

  private func answer(
    _ ask: SessionAsk, from hello: SessionHello, through launcher: any Launching,
  ) async {
    switch ask {
    case let .start(request, row):
      await start(request, as: row, from: hello, through: launcher)
    case let .cancel(id):
      /// A session may only cancel work of its own. Nothing is said back about
      /// somebody else's: it is not this session's to know about.
      guard let held = await attachments.holding(id),
            held.session == hello.origin.session else { return }
      await held.handle?.cancel()
      if let handle = held.handle {
        await finish(handle)
      }
    }
  }

  private func start(
    _ request: LaunchRequest,
    as row: String,
    from hello: SessionHello,
    through launcher: any Launching,
  ) async {
    /// A retiring daemon takes no new work. The whole point of retiring is
    /// that it ends.
    guard await attachments.retiring == nil else { return }
    let session = hello.origin.session
    guard let handle = try? await launcher.launch(stamp(request, with: hello), as: row) else {
      return
    }
    await attachments.take(HeldDispatch(id: request.id, session: session, handle: handle))
    Task { await finish(handle) }
  }

  /// What the session SAID, over anything the request states for itself. A
  /// session cannot file work under another session's name, and the daemon's
  /// own process never appears on a record.
  private func stamp(_ request: LaunchRequest, with hello: SessionHello) -> LaunchRequest {
    LaunchRequest(
      id: request.id,
      intent: request.intent,
      origin: hello.origin,
      invocation: placed(request.invocation, for: hello),
      provider: request.provider,
      toolServers: request.toolServers,
      standingText: request.standingText,
      workspaceProvisioned: request.workspaceProvisioned,
    )
  }

  /// A worker whose ask names no workspace runs where the SESSION is, never
  /// where the daemon is: the daemon left the directory it was started in, and
  /// a worker inheriting that would run at the root of the disk.
  private func placed(
    _ invocation: InvocationRequest, for hello: SessionHello,
  ) -> InvocationRequest {
    guard invocation.workspace == nil else { return invocation }
    return InvocationRequest(
      task: invocation.task,
      model: invocation.model,
      effort: invocation.effort,
      workspace: hello.workingDirectory,
      resume: invocation.resume,
      hasStandingText: invocation.hasStandingText,
    )
  }

  /// The credentials THIS session's workers resolve against: the file beside
  /// the configuration first, then the shell that session came from. Which
  /// shell started the DAEMON never decides which key a session's worker gets.
  func credentials(for hello: SessionHello) -> any Credentials {
    ResolvedCredentials(file: credentialFile, environment: hello.environment)
  }
}

private extension Daemon {
  /// EVERY ENDING CLAIMED AND MADE DURABLE BEFORE ANY WORKER IS SIGNALLED, so
  /// a caller reads cowork's own ending rather than the failure cowork's own
  /// signal would otherwise have produced. All of them, then all the signals:
  /// a worker that wedges on the way out must not leave the ones behind it
  /// unclaimed.
  private func drain(because reason: String) async -> Departure {
    await attachments.beginDrain()
    let holding = await attachments.everything
    let now = await wall.date
    var failed: RecordStoreFailure?
    for dispatch in holding {
      do {
        try await records.end(
          dispatch.id, with: Ending(state: .cancelled, at: now, reason: reason),
        )
      } catch RecordStoreFailure.alreadyEnded {
        continue
      } catch { failed = error }
    }
    // A refused durable claim is a refused shutdown, not permission to signal
    // unclaimed work. Retain the attachments so the refusal describes reality.
    if let failed {
      return .refused(message: SettlementFault.ending(failed).description, status: 74)
    }
    for dispatch in holding {
      await dispatch.handle?.cancel()
      if let handle = dispatch.handle {
        await finish(handle)
      } else {
        await attachments.finished(dispatch.id)
      }
    }
    if let fault = await attachments.settlementFault {
      return .refused(message: fault.description, status: 74)
    }
    return .stopped
  }

  private func finish(_ handle: any LaunchHandle) async {
    do {
      _ = try await handle.settled()
      await attachments.finished(handle.id)
    } catch {
      await attachments.faulted(handle.id, with: error)
    }
  }
}
