import CoworkBackends
import CoworkConfig
import CoworkFailures
import CoworkRecords
import CoworkRegistry
import CoworkTransport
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
public struct Daemon: Sendable, FailureSaying {
  /// Everything this daemon owes an ending to. Public because it is what a
  /// person — and a test — reads to know what the daemon is holding.
  public let attachments: Attachments
  let backends: (any BackendServing)?
  /// What runs a backend's own programs, for a listing or a proof, when no
  /// whole service is given. Left alone, real processes.
  let backendPrograms: (any BackendProgramRunning)?
  let conversationService: any ConversationServing

  let lease = ServingLease()
  let ownership: DispatchOwnership
  let configurationPath: String
  let recordsPath: String
  let build: String
  let executablePath: String
  let naming: any BuildNaming
  let identifying: any ProcessIdentifying
  let observing: any ProcessObserving
  let signalling: any ProcessSignalling
  private let locking: any Locking
  private let detaching: any Detaching
  let signals: any SignalWatching
  let accepting: any Accepting
  let clock: any Clock<Duration>
  let wall: any WallClock
  let lastGood: LastGood
  /// The file on disk, looked at for each answer a session is given.
  let onDisk: any ConfigurationWatching
  let records: any RecordStoring
  /// What each host task watches, kept beside the records.
  let taskNotes: any TaskNoteStoring
  var output: any OutputStoring
  private let suppliedOutput: Bool
  let launchers: (any LauncherMaking)?
  /// What starts a worker's program when no launchers were handed in: the
  /// kernel, unless a test hands in a spawner of its own.
  let spawner: any ProcessSpawning
  let credentialFile: any CredentialSource
  /// Default sealed-transcript TTL when the configuration omits it.
  let keeping: Duration
  /// How often the retirement watch looks. It has to be a watch rather than a
  /// check at a convenient moment: the last worker of a draining daemon may
  /// finish an hour after the session that retired it hung up, and nothing else
  /// would be awake to notice.
  let watchingEvery: Duration
  /// Where a failure's detail is written: the daemon's stderr, the log beside
  /// its socket.
  let failures: any FailureReporting
  /// The daemon's own log, where a stop is written down.
  let log: any DaemonLogWriting
  /// The survivor survey an adopted worker's observed ending runs. Nil, the
  /// default, runs none: a daemon over a made-up process table must never
  /// search the real machine.
  let surveying: (any ContainmentSurveying)?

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
    taskNotes: (any TaskNoteStoring)? = nil,
    backends: (any BackendServing)? = nil,
    backendPrograms: (any BackendProgramRunning)? = nil,
    naming: any BuildNaming = ExecutableDigest(),
    identifying: any ProcessIdentifying = SystemProcessIdentity(),
    observing: any ProcessObserving = Readiness.shared,
    signalling: any ProcessSignalling = SystemProcessSignals(),
    clock: any Clock<Duration> = ContinuousClock(),
    wall: any WallClock = SystemClock(),
    keeping: Duration = .seconds(14 * 24 * 60 * 60),
    watchingEvery: Duration = .milliseconds(250),
    failures: any FailureReporting = StandardErrorFailures(),
    log: any DaemonLogWriting = StandardErrorLog(),
    surveying: (any ContainmentSurveying)? = nil,
    observingHeld: any HeldObserving = UnobservedHolding(),
    spawner: any ProcessSpawning = ProcessSpawner(),
  ) {
    self.failures = failures
    self.log = log
    self.surveying = surveying
    attachments = Attachments(clock: clock, observing: observingHeld)
    let conversationService = conversations(records: records)
    self.conversationService = conversationService
    ownership = DispatchOwnership(root: recordsPath, locking: locking)
    self.configurationPath = configurationPath
    self.recordsPath = recordsPath
    self.build = build
    self.executablePath = executablePath
    self.naming = naming
    self.identifying = identifying
    self.observing = observing
    self.signalling = signalling
    self.locking = locking
    self.detaching = detaching
    self.signals = signals
    self.accepting = accepting
    self.clock = clock
    self.wall = wall
    lastGood = LastGood(reading: configuration, failures: failures)
    onDisk = ConfigurationOnDisk(reading: configuration)
    self.records = records
    self.taskNotes = taskNotes ?? FileTaskNoteStore(root: URL(filePath: recordsPath))
    suppliedOutput = output != nil
    self.output = output ?? FileOutputStore(root: URL(filePath: recordsPath))
    self.launchers = launchers
    self.spawner = spawner
    self.credentialFile = credentialFile
    self.backends = backends
    self.backendPrograms = backendPrograms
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
    if let lost = await takeTheLease(noting: paths.servingProcess) {
      return lost
    }

    /// Only now, because a cowork that lost the race must never leave a note
    /// behind claiming to be the one serving.
    do {
      _ = try await detaching.detach(recordingServingProcessAt: paths.servingProcess)
    } catch let refusal {
      await lease.surrender(accepting)
      return .refused(refusal, status: 74)
    }

    let configured: Daemon
    do {
      configured = try await configuredForServing()
    } catch let fault {
      await lease.surrender(accepting)
      return .refused(fault, status: 78)
    }

    do {
      try await configured.inherit()
    } catch {
      await ownership.releaseAll()
      await lease.surrender(accepting)
      return .refused(InheritanceFault(error), status: 74)
    }
    await configured.reconcileStandingCarriers()
    await configured.sweepByAge()

    let departure = await configured.serve()
    await lease.surrender(accepting)
    await ownership.releaseAll()
    return departure
  }

  /// Both serving locks, held by the lease; nil once they are, or how this
  /// cowork departs when it cannot have them. From here every departure
  /// surrenders the lease, and the lease takes back the note detaching is
  /// about to write — whether or not it got that far — so no refusal leaves a
  /// note naming a process that is not serving.
  private func takeTheLease(noting note: String) async -> Departure? {
    let held: any LockHolding
    do {
      held = try await NativeRecordsLock(root: recordsPath, locking: locking)
        .take(for: configurationPath)
    } catch let refusal {
      if case .alreadyServed = refusal {
        return .alreadyServed
      }
      return .refused(refusal, status: 74)
    }

    do {
      let rootLock = try await locking.takeOwnership(
        at: URL(filePath: recordsPath).appending(path: ".serving").path(),
      )
      await lease.hold(
        configuration: held,
        records: rootLock,
        noteAt: note,
        writtenBy: detaching,
      )
      return nil
    } catch {
      await held.release()
      if case .alreadyServed = error {
        return .alreadyServed
      }
      return .refused(error, status: 74)
    }
  }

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
}
