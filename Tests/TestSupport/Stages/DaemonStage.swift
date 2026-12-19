import CoworkConfig
import CoworkDaemon
import CoworkRecords
import CoworkTransport
import CoworkWorkers
import Foundation

/// Everything a daemon test needs, in memory.
///
/// Every seam is a fake: the lock takes no file, the detacher detaches nothing,
/// the stop signal is delivered by hand, sessions are handed in rather than
/// accepted, the clock is a dial and the workers are scripted. Nothing here
/// starts a process, takes a socket, changes this process's session or waits on
/// real time.
public struct DaemonStage: Sendable {
  public let daemon: Daemon
  public let journal = DaemonJournal()
  public let lock: MockLock
  public let detacher: MockRecordingDetacher
  public let signals = MockHandSignals()
  public let acceptor: MemoryAcceptor
  public let clock: ManualClock
  /// The dial a parked wait's record watch re-reads on, apart from `clock`
  /// so turning time for one never re-reads for the other.
  public let rereads = ManualClock()
  public let configuration: MockScriptedConfiguration
  /// The records the daemon writes to, journalled. Read through this.
  public let records: MockJournalledRecords
  public let output: MemoryOutputStore
  /// What each host task watches.
  public let taskNotes: any TaskNoteStoring
  public let spawner: MockSpawner
  public let launchers: MockJournalledLaunchers
  /// Told each time what the daemon holds changes.
  public let held = MockHeldObserver()
  /// Where the configuration and the daemon's own files live for this test.
  public let root: TemporaryRoot
  public let configurationPath: String
  /// Where the daemon writes what a failure knows.
  public let failures = MemoryFailureReporter()

  /// The build this daemon is, and where its own binary lives.
  public static let build = "sha-this-daemon"
  public static let ownPath = "/usr/local/bin/cowork"
  public static let recordsPath = "/records"

  public init(
    at configurationAt: String? = nil,
    script: MockSpawner.Script = MockSpawner.Script(lingers: .seconds(600)),
    configuration: [MockScriptedConfiguration.Says] = [],
    afterwards: MockScriptedConfiguration.Says = .loads(MockScriptedConfiguration.oneRow()),
    keeping: Duration = .seconds(14 * 24 * 60 * 60),
    over memory: MemoryRecordStore = MemoryRecordStore(),
    detaching: MockRecordingDetacher? = nil,
    /// A refusal the stage's own journalled detacher answers the note with.
    refusingToDetach: DetachRefusal? = nil,
    clocking: (any Clock<Duration>)? = nil,
    wall: (any WallClock)? = nil,
    /// A real way in, for the tests that need one. Left alone, sessions are
    /// handed straight in and no socket exists anywhere.
    accepting: (any Accepting)? = nil,
    /// Which build this daemon is, and where its own binary lives. Left alone
    /// they are made-up names; a test proving the build rules end to end names
    /// real files here so the digests are real ones.
    build: String = DaemonStage.build,
    naming: any BuildNaming = ExecutableDigest(),
    executablePath: String = DaemonStage.ownPath,
    watchingEvery: Duration = .seconds(1),
    /// The retention this stage's output store keeps to. Left alone it keeps
    /// everything, which is what a configuration saying nothing means.
    ceilings: OutputCeilings = .none,
    /// Where task notes are kept. Left alone, in memory.
    taskNotes: (any TaskNoteStoring)? = nil,
    /// A made-up process table standing in for the kernel when the daemon
    /// adopts, watches and signals a worker it inherited. Left alone, the kernel.
    processes: MockProcessTable? = nil,
  ) throws {
    root = try TemporaryRoot()
    configurationPath = configurationAt
      ?? root.url.appending(path: "config.toml").path(percentEncoded: false)
    lock = MockLock(journal: journal)
    detacher = detaching ?? MockRecordingDetacher(refusing: refusingToDetach, journal: journal)
    acceptor = MemoryAcceptor(journal: journal)
    clock = ManualClock()
    self.configuration = MockScriptedConfiguration(
      at: configurationPath, configuration, afterwards: afterwards, journal: journal,
    )
    records = MockJournalledRecords(records: memory, journal: journal)
    output = MemoryOutputStore(records: memory, ceilings: ceilings)
    self.taskNotes = taskNotes ?? MemoryTaskNoteStore()
    spawner = MockSpawner(fallback: script)
    launchers = Self.launchers(
      records: records,
      output: output,
      spawner: spawner,
      journal: journal,
    )
    daemon = Daemon(
      configurationPath: configurationPath,
      recordsPath: Self.recordsPath,
      build: build,
      executablePath: executablePath,
      locking: lock,
      detaching: detacher,
      signals: signals,
      accepting: accepting ?? acceptor,
      configuration: self.configuration,
      records: records,
      launchers: launchers,
      credentialFile: CredentialFile(besides: configurationPath),
      output: output,
      taskNotes: self.taskNotes,
      naming: naming,
      identifying: processes ?? SystemProcessIdentity(),
      observing: processes ?? Readiness.shared,
      signalling: processes ?? SystemProcessSignals(),
      clock: clocking ?? clock,
      rereading: rereads,
      wall: wall ?? clock,
      keeping: keeping,
      watchingEvery: watchingEvery,
      failures: failures,
      observingHeld: held,
    )
  }

  /// Starts the daemon. Its departure arrives on the answered task.
  public func start() -> Task<Departure, Never> {
    Task { await daemon.run() }
  }

  /// What a session says about itself. Everything it does not care about is
  /// this daemon's own, so an attach succeeds unless the test says otherwise.
  public func hello(
    session: String? = "s_one",
    pid: Int32 = 900,
    at workingDirectory: String = "/work/one",
    environment: [String: String] = [:],
    recordsPath: String = DaemonStage.recordsPath,
    build: String = DaemonStage.build,
    naming: any BuildNaming = ExecutableDigest(),
    executablePath: String? = DaemonStage.ownPath,
    lineage: String? = nil,
  ) -> SessionHello {
    var stated = environment
    stated[SessionHello.lineageVariable] = session
    return SessionHello(
      processID: pid,
      workingDirectory: workingDirectory,
      environment: stated,
      recordsPath: recordsPath,
      configurationPath: configurationPath,
      build: build,
      executablePath: executablePath,
      lineage: lineage,
    )
  }

  /// A connection that says who it is and is handed straight in.
  @discardableResult
  public func attach(_ hello: SessionHello) async -> MemorySession {
    let session = MemorySession(saying: hello)
    await acceptor.hand(session)
    return session
  }

  /// One dispatch a session asks for. The origin it carries is deliberately
  /// wrong: the daemon replaces it with what the session said.
  public func request(
    _ number: Int,
    task: String = "do the thing",
    workspace: String? = nil,
    origin: Origin = Origin(session: "an-impostor"),
  ) -> LaunchRequest {
    LaunchRequest(
      id: Self.id(number),
      intent: "dispatch \(number)",
      origin: origin,
      invocation: InvocationRequest(task: task, workspace: workspace),
    )
  }

  /// A record a previous daemon left behind, still reading running.
  public func leftRunning(
    _ number: Int, session: String = "s_one", startedAt: Date = Date(timeIntervalSince1970: 0),
  ) -> Record {
    Record(
      id: Self.id(number),
      backend: "c",
      intent: "left by a daemon that is gone",
      origin: Origin(session: session),
      startedAt: startedAt,
    )
  }

  /// Starts the daemon, and answers something that can be ASKED whether it has
  /// gone yet — which a task cannot be, without waiting for it.
  public func startWatched() -> (Task<Departure, Never>, Departed) {
    let departed = Departed()
    let running = Task {
      let departure = await daemon.run()
      await departed.note(departure)
      return departure
    }
    return (running, departed)
  }

  /// Stops the daemon and waits for it to go, so no test leaves one serving.
  @discardableResult
  public func stop(_ running: Task<Departure, Never>) async -> Departure {
    await signals.deliverStop()
    return await running.value
  }

  /// A live worker finishes of its own accord, as one that ran out of work
  /// would. The scripted process ends; the launcher settles the record; the
  /// daemon lets it go.
  public func finish(_ which: Int) async {
    await spawner.handles[which].stop(gracePeriod: .zero)
  }

  /// The records still reading running, oldest first.
  public func stillRunning() async -> [DispatchID] {
    let running = await (try? records.running()) ?? []
    return running.map(\.id)
  }

  /// A predictable dispatch id, ordered by its number.
  public static func id(_ number: Int) -> DispatchID {
    var random = SeededGenerator(seed: UInt64(number))
    return DispatchID(minting: &random, at: UInt64(number))
  }

  private static func launchers(
    records: MockJournalledRecords,
    output: MemoryOutputStore,
    spawner: MockSpawner,
    journal: DaemonJournal,
  ) -> MockJournalledLaunchers {
    MockJournalledLaunchers(
      making: launcherFactory(records: records, output: output, spawner: spawner),
      journal: journal,
    )
  }
}

private extension DaemonStage {
  /// The daemon's launchers, their timeouts on a dial of their own that no
  /// test turns: the stage's dial is turned through hours and fortnights, and
  /// a row's timeout must not ride on it.
  static func launcherFactory(
    records: any RecordStoring,
    output: any OutputStoring,
    spawner: any ProcessSpawning,
  ) -> LauncherFactory {
    LauncherFactory(
      records: records,
      output: output,
      spawner: spawner,
      coworkExecutable: ownPath,
      clock: ManualClock(),
      identifying: MockStatedProcessIdentity(nil),
    )
  }
}
