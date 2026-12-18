import CoworkBackends
import CoworkConfig
import CoworkDaemon
import CoworkRecords
import CoworkTransport
import CoworkWorkers

/// Independent daemons can share just the seams a regression puts in contention.
public struct DaemonRig: Sendable {
  public let stage: DaemonStage
  public let daemon: Daemon
  public let signals = MockHandSignals()
  public let acceptor = MemoryAcceptor()
  /// Where the daemon writes what a failure knows: the stage's own, so a rig
  /// built inside another rig is read through the stage it was given.
  public var failures: MemoryFailureReporter {
    stage.failures
  }

  public let recordsPath: String
  private let build: String

  public init(
    stage: DaemonStage,
    recordsPath: String = DaemonStage.recordsPath,
    configurationPath: String? = nil,
    records: (any RecordStoring)? = nil,
    output: (any OutputStoring)? = nil,
    locking: (any Locking)? = nil,
    accepting: (any Accepting)? = nil,
    detaching: (any Detaching)? = nil,
    launchers: (any LauncherMaking)? = nil,
    backends: (any BackendServing)? = nil,
    build: String = DaemonStage.build,
    naming: any BuildNaming = ExecutableDigest(),
    identifying: any ProcessIdentifying = SystemProcessIdentity(),
    observing: any ProcessObserving = Readiness.shared,
  ) {
    self.stage = stage
    self.build = build
    self.recordsPath = recordsPath
    let path = configurationPath ?? stage.configurationPath
    daemon = Daemon(
      configurationPath: path,
      recordsPath: recordsPath,
      build: build,
      executablePath: DaemonStage.ownPath,
      locking: locking ?? stage.lock,
      detaching: detaching ?? stage.detacher,
      signals: signals,
      accepting: accepting ?? acceptor,
      configuration: stage.configuration,
      records: records ?? stage.records,
      launchers: launchers ?? stage.launchers,
      credentialFile: CredentialFile(besides: path),
      output: output ?? stage.output,
      backends: backends,
      naming: naming,
      identifying: identifying,
      observing: observing,
      clock: stage.clock,
      wall: stage.clock,
      watchingEvery: .seconds(1),
      failures: stage.failures,
    )
  }

  public func start() -> (Task<Departure, Never>, Departed) {
    let departed = Departed()
    let task = Task {
      let result = await daemon.run()
      await departed.note(result)
      return result
    }
    return (task, departed)
  }

  public func attach() async -> MemorySession {
    let session = MemorySession(saying: stage.hello(recordsPath: recordsPath, build: build))
    await acceptor.hand(session)
    return session
  }

  public func stop(_ task: Task<Departure, Never>) async {
    await signals.deliverStop()
    _ = await task.value
  }
}
