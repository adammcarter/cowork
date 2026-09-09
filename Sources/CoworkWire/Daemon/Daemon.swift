import CoworkBackends
import CoworkConfig
import CoworkRecords
import CoworkRegistry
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
  let waits: Waits
  let backends: (any BackendServing)?
  let conversationService: any ConversationServing

  private let lease = ServingLease()
  let ownership: DispatchOwnership
  private let configurationPath: String
  private let recordsPath: String
  private let build: String
  private let executablePath: String
  private let naming: any BuildNaming
  private let identifying: any ProcessIdentifying
  private let observing: any ProcessObserving
  private let locking: any Locking
  private let detaching: any Detaching
  private let signals: any SignalWatching
  private let accepting: any Accepting
  private let clock: any Clock<Duration>
  private let wall: any WallClock
  private let lastGood: LastGood
  let records: any RecordStoring
  var output: any OutputStoring
  private let suppliedOutput: Bool
  private let launchers: (any LauncherMaking)?
  private let credentialFile: any CredentialSource
  /// Default sealed-transcript TTL when the configuration omits it.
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
    launchers: (any LauncherMaking)? = nil,
    credentialFile: any CredentialSource,
    output: (any OutputStoring)? = nil,
    backends: (any BackendServing)? = nil,
    naming: any BuildNaming = ExecutableDigest(),
    identifying: any ProcessIdentifying = SystemProcessIdentity(),
    observing: any ProcessObserving = Readiness.shared,
    clock: any Clock<Duration> = ContinuousClock(),
    wall: any WallClock = SystemClock(),
    keeping: Duration = .seconds(14 * 24 * 60 * 60),
    watchingEvery: Duration = .milliseconds(250),
  ) {
    attachments = Attachments()
    let conversationService = conversations(records: records)
    self.conversationService = conversationService
    waits = Waits(records: records, questions: conversationService, clock: clock)
    ownership = DispatchOwnership(root: recordsPath, locking: locking)
    self.configurationPath = configurationPath
    self.recordsPath = recordsPath
    self.build = build
    self.executablePath = executablePath
    self.naming = naming
    self.identifying = identifying
    self.observing = observing
    self.locking = locking
    self.detaching = detaching
    self.signals = signals
    self.accepting = accepting
    self.clock = clock
    self.wall = wall
    lastGood = LastGood(reading: configuration)
    self.records = records
    suppliedOutput = output != nil
    self.output = output ?? FileOutputStore(root: URL(filePath: recordsPath))
    self.launchers = launchers
    self.credentialFile = credentialFile
    self.backends = backends
    self.keeping = keeping
    self.watchingEvery = watchingEvery
  }
}

public extension Daemon {
  /// The whole life of the daemon. Returns when it has gone, and says why.
  func run() async -> Departure {
    let paths = DaemonPaths(configuration: configurationPath)
    /// THE LOCK FIRST, before anything expensive and before anything a second
    /// cowork would have to undo. Losing the race is not a failure: it means
    /// somebody else is already serving this configuration, which is exactly
    /// what whoever started this one wanted.
    let held: any LockHolding
    do {
      held = try await NativeRecordsLock(root: recordsPath, locking: locking)
        .take(for: configurationPath)
    } catch let refusal {
      if case .alreadyServed = refusal {
        return .alreadyServed
      }
      return .refused(message: refusal.description, status: 74)
    }

    do {
      let rootLock = try await locking.takeOwnership(
        at: URL(filePath: recordsPath).appending(path: ".serving").path(),
      )
      await lease.hold(configuration: held, records: rootLock)
    } catch {
      await held.release()
      if case .alreadyServed = error {
        return .alreadyServed
      }
      return .refused(message: error.description, status: 74)
    }

    /// Only now, because a cowork that lost the race must never leave a note
    /// behind claiming to be the one serving.
    do {
      _ = try await detaching.detach(recordingServingProcessAt: paths.servingProcess)
    } catch let refusal {
      await lease.surrender(accepting)
      return .refused(message: refusal.description, status: 74)
    }

    let configured: Daemon
    do {
      configured = try await configuredForServing()
    } catch let fault {
      await lease.surrender(accepting)
      return .refused(message: "cowork: \(fault.description)", status: 78)
    }

    do {
      try await configured.inherit()
    } catch {
      await ownership.releaseAll()
      await lease.surrender(accepting)
      return .refused(message: "cowork could not inherit: \(error)", status: 74)
    }
    await conversationService.noticeQuestions(with: waits)
    await configured.sweepByAge()

    let departure = await configured.serve()
    await lease.surrender(accepting)
    await ownership.releaseAll()
    return departure
  }
}

extension Daemon {
  /// One startup snapshot fixes the shared budget across session reloads.
  private func configuredForServing() async throws(ConfigurationFault) -> Daemon {
    try await lastGood.establish()
    var configured = self
    do { configured.output = try await configuredOutput() } catch {
      throw ConfigurationFault(
        path: configurationPath,
        reason: "invalid output retention: \(error)",
      )
    }
    return configured
  }

  private func configuredOutput() async throws -> any OutputStoring {
    guard !suppliedOutput, let retention = await lastGood.current?.retention else { return output }
    return try FileOutputStore(
      root: URL(filePath: recordsPath),
      ceilings: OutputCeilings(
        liveBytesPerSource: retention.liveBytesPerSource,
        liveBytesTotal: retention.liveBytesTotal,
        sealedBytesTotal: retention.sealedBytesTotal,
      ),
    )
  }

  /// THE WORKERS THIS DAEMON INHERITED.
  ///
  /// It holds both serving locks. A per-record claim distinguishes an abandoned
  /// worker from one still owned by a retiring predecessor. Only abandoned
  /// claims are inherited; the predecessor keeps settling its own workers. Taken on BEFORE the first session may
  /// attach and before the retirement watch can run, so a daemon asked to
  /// retire before anybody connects still counts the worker it adopted. A
  /// daemon that retired out from under an inherited worker would be killing
  /// work that had just survived one death.
  private func inherit() async throws {
    let inventory = try await records.inventory()
    await attachments.refusedInheritance(inventory.refusals)
    for record in try await records.uncompleted() {
      do { try await ownership.claim(record.id) } catch {
        if case .alreadyServed = error {
          await ownership.postpone(record.id)
          continue
        }
        throw error
      }
      try await adoptClaimed(record.id)
    }
  }

  private func retryInheritance() async throws {
    // A record skipped while its predecessor held custody remains unfinished
    // work on every tick, including when that predecessor had chosen an ending.
    for record in try await records.uncompleted() {
      guard await !attachments.stopping else { return }
      guard await attachments.holding(record.id) == nil else { continue }
      do { try await ownership.claim(record.id) } catch {
        if case .alreadyServed = error {
          await ownership.postpone(record.id)
          continue
        }
        throw error
      }
      try await adoptClaimed(record.id)
    }
  }

  private func adoptClaimed(_ id: DispatchID) async throws {
    // A predecessor may have settled between enumeration and claim acquisition.
    guard let record = try await records.read(id), !record.id.isLegacy, record.completion == nil,
          await attachments.reserveInheritance(record)
    else {
      await ownership.release(id)
      return
    }
    guard let pid = record.pid, pid > 1, let birth = record.processStartTime else {
      await lost(record)
      return
    }
    guard await identifying.startTime(of: pid) == birth else {
      await lost(record)
      return
    }
    let handle = AdoptedLaunch(
      record: record,
      pid: pid,
      records: records,
      output: output,
      observing: observing,
      identifying: identifying,
      clock: clock,
      wall: wall,
    )
    await handle.follow()
    await attachments.launched(HeldDispatch(
      id: record.id, session: record.origin.session, handle: handle,
    ))
    Task {
      if record.ending?.state == .cancelled || record.ending?.state == .timedOut {
        await handle.cancel()
      }
      await finishInherited(handle)
    }
  }

  private func lost(_ record: Record) async {
    let handle = LostLaunch(record: record, records: records, output: output)
    await attachments.launched(HeldDispatch(
      id: record.id, session: record.origin.session, handle: handle,
    ))
    await finishInherited(handle)
  }

  private func finishInherited(_ handle: any LaunchHandle) async {
    await finish(handle)
    if let completed = try? await records.read(handle.id)?.completion {
      for note in completed.notes {
        await attachments.noteInheritance("cowork: dispatch \(handle.id.value): \(note)")
      }
    }
  }

  /// ONCE, at startup, at the same point in the daemon's life this used to run
  /// at in a session's: a machine that comes back after a fortnight off has a
  /// root full of expired transcripts and no seal coming. Once per session
  /// would be a sweep running beside somebody's live launches.
  private func sweepByAge() async {
    let now = await wall.date
    let seconds = await lastGood.current?.retention.ttlSeconds.map(Double.init) ?? keeping.inSeconds
    await StartupOutputRetention(records: records, output: output)
      .sweep(before: now.addingTimeInterval(-seconds))
  }

  private func serve() async -> Departure {
    await DaemonService(
      attachments: attachments,
      lease: lease,
      signals: signals,
      accepting: accepting,
      clock: clock,
      watchingEvery: watchingEvery,
      drain: { await drain(because: $0) },
      tick: { try await retryInheritance()
        await reapCompleted()
      },
      attend: { await serve($0) },
    ).run()
  }

  /// Release placeholder holdings only when durable completion is available.
  /// Pending launches and an active stop retain their joined lifecycle paths.
  private func reapCompleted() async {
    guard await !attachments.stopping else { return }
    guard let all = try? await records.list() else { return }
    let completed = Set(all.filter { $0.completion != nil }.map(\.id))
    for dispatch in await attachments.everything
      where dispatch.handle == nil && completed.contains(dispatch.id)
    {
      guard await !attachments.stopping,
            await !attachments.isLaunching(dispatch.id) else { continue }
      await finished(dispatch.id)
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
    guard hello.configurationPath == configurationPath else {
      await connection.say(.refused(
        message: "cowork is serving configuration \(configurationPath) and this session expects "
          + "\(ClientExcerpt.of(hello.configurationPath)) — one cowork is one configuration file.",
        status: 78,
      ))
      await connection.close()
      return
    }
    /// One daemon is one records root. A session expecting a different one is
    /// refused BY NAME rather than having its work filed somewhere it will
    /// never look for it.
    guard hello.recordsPath == recordsPath else {
      await connection.say(.refused(
        message: "cowork is serving \(recordsPath) and this session expects "
          + "\(ClientExcerpt.of(hello.recordsPath)) — one cowork is one records root.",
        status: 78,
      ))
      await connection.close()
      return
    }
    guard hello.build == build else {
      await meetADifferentBuild(hello, on: connection)
      return
    }
    await attend(hello, on: connection)
  }

  /// Admitted. From here the session is served under today's configuration —
  /// or under the last one that loaded, said plainly.
  private func attend(_ hello: SessionHello, on connection: any SessionConnection) async {
    var notes = await attachments.inheritanceRefusals
    if let refusal = await accepting.connectionRefusal {
      notes.append(refusal.description)
    }
    var source: any ConfigurationDescribing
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

    guard let selected = await sessionConfiguration(source, hello: hello, on: connection)
    else { return }
    source = selected

    await attachments.attach(hello)
    let session = hello.origin.session
    await connection.say(.serving(
      notes: notes, resuming: attachments.live(for: session),
    ))

    let making = launchers ?? LauncherFactory(
      records: records,
      output: output,
      spawner: ProcessSpawner(),
      coworkExecutable: executablePath,
      workerRouting: ["COWORK_CONFIG": configurationPath, "COWORK_RECORDS": recordsPath],
      identifying: identifying,
    )
    let launcher = await making.launcher(for: source, credentials: credentials(for: hello))
    await serveRequests(connection, hello: hello, launcher: launcher, source: source)
    /// **THE SESSION HUNG UP, AND ITS WORKERS STAY.** The process is still
    /// running, still holding the pipes, and a reconnect is a hang-up followed
    /// by a new connection from the same place. Ending the work on hang-up is
    /// the one thing the daemon was built to make unnecessary.
    await attachments.detach(session)
    await connection.close()
  }

  private func serveRequests(
    _ connection: any SessionConnection,
    hello: SessionHello,
    launcher: any Launching,
    source: any ConfigurationDescribing,
  ) async {
    let registry: any RegistryAnswering = RegistryReader(
      ledger: ledger(records: records),
      waits: waits,
    )
    let pending = PendingRequests()
    for await ask in await connection.asks() {
      switch ask {
      case .status, .list, .tags, .wait:
        await pending.start(ask, through: registry, on: connection)
      case .startCorrelated, .cancelCorrelated, .output, .backends, .backendModels, .backendProve:
        await answerToolAsk(ask, from: hello, source: source, launcher: launcher, on: connection)
      case .start, .cancel, .conversation, .conversationStatus, .showed, .followUp:
        await answer(ask, from: hello, source: source, through: launcher, on: connection)
      }
    }
    await pending.close()
    await registry.close()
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
    guard isInstalled(hello) else {
      let supplied = hello.executablePath == executablePath
        ? "the claimed install" : hello.executablePath ?? "an unknown path"
      await connection.say(.refused(
        message: "cowork: this session is a different build "
          + "(\(ClientExcerpt.of(supplied))) from the cowork serving this "
          + "machine. Install it, or run it against a configuration "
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
    await lease.surrender(accepting)
    let live = await attachments.liveCount
    await connection.say(.retiring(reason: live == 0
        ? "a newer cowork is installed and this one has nothing left to finish"
        : "a newer cowork is installed; this one is finishing \(live) dispatch"
        + (live == 1 ? "" : "es") + " before it goes"))
    await connection.close()
  }

  private func isInstalled(_ hello: SessionHello) -> Bool {
    guard hello.executablePath == executablePath else { return false }
    let installed = naming.build(of: executablePath)
    return installed != ExecutableDigest.unknown && installed != build && installed == hello.build
  }

  private func answer(
    _ ask: SessionAsk,
    from hello: SessionHello,
    source: any ConfigurationDescribing,
    through launcher: any Launching,
    on connection: any SessionConnection,
  ) async {
    switch ask {
    case .startCorrelated, .cancelCorrelated, .output, .backends, .backendModels, .backendProve,
         .status, .list, .tags, .wait:
      break
    case .conversation, .conversationStatus, .showed, .followUp:
      await answerConversation(ask, from: hello, source: source, through: launcher, on: connection)
    case let .start(request, row):
      await start(request, as: row, from: hello, through: launcher, on: connection)
    case let .cancel(id):
      /// A session may only cancel work of its own. Nothing is said back about
      /// somebody else's: it is not this session's to know about.
      guard let held = await attachments.holding(id),
            held.session == hello.origin.session else { return }
      await attachments.launchComplete(id)
      guard let ready = await attachments.holding(id) else { return }
      await ready.handle?.cancel()
      if let handle = ready.handle {
        await finish(handle)
      } else {
        await finished(id)
      }
    }
  }

  func finished(_ id: DispatchID) async {
    await conversationService.detach(id)
    await ownership.release(id)
    await attachments.finished(id)
  }

  /// The credentials THIS session's workers resolve against: the file beside
  /// the configuration first, then the shell that session came from. Which
  /// shell started the DAEMON never decides which key a session's worker gets.
  func backendService(for hello: SessionHello) -> any BackendServing {
    backends ?? backendServices(credentials: credentials(for: hello), clock: clock)
  }

  func credentials(for hello: SessionHello) -> any Credentials {
    ResolvedCredentials(file: credentialFile, environment: hello.environment)
  }
}

extension Daemon {
  /// EVERY ENDING CLAIMED AND MADE DURABLE BEFORE ANY WORKER IS SIGNALLED, so
  /// a caller reads cowork's own ending rather than the failure cowork's own
  /// signal would otherwise have produced. All of them, then all the signals:
  /// a worker that wedges on the way out must not leave the ones behind it
  /// unclaimed.
  private func drain(because reason: String) async -> Departure {
    await attachments.launchesComplete()
    await attachments.beginDrain()
    let holding = await attachments.everything
    let now = await wall.date
    var failed: [RecordStoreFailure] = []
    var persisted: [HeldDispatch] = []
    for dispatch in holding {
      do {
        try await records.end(
          dispatch.id, with: Ending(state: .cancelled, at: now, reason: reason),
        )
      } catch RecordStoreFailure.alreadyEnded {
        // The existing durable ending also authorizes joining this worker.
      } catch {
        failed.append(error)
        continue
      }
      persisted.append(dispatch)
    }
    await withTaskGroup(of: Void.self) { group in
      for dispatch in persisted {
        group.addTask {
          await dispatch.handle?.cancel()
          if let handle = dispatch.handle {
            await finish(handle)
          }
        }
      }
    }
    for dispatch in persisted {
      await attachments.finished(dispatch.id)
    }
    // Keep failed writes accounted for, but first honor every successful claim.
    if !failed.isEmpty {
      return .refused(
        message: failed.map { SettlementFault.ending($0).description }.joined(separator: "; "),
        status: 74,
      )
    }
    if let fault = await attachments.settlementFault {
      return .refused(message: fault.description, status: 74)
    }
    return .stopped
  }

  func finish(_ handle: any LaunchHandle) async {
    do {
      let ending = try await handle.settled()
      await waits.settled(handle.id, with: ending)
      // The stop owns claims until every cancellation has finished.
      guard await !attachments.stopping else { return }
      await finished(handle.id)
    } catch {
      await waits.faulted(handle.id, with: error)
      await attachments.faulted(handle.id, with: error)
    }
  }
}
