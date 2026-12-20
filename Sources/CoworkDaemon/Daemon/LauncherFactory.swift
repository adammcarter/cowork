import CoworkBackends
import CoworkConfig
import CoworkFiles
import CoworkRecords
import CoworkTransport
import CoworkWorkers

/// `LauncherMaking` that builds the one real launcher. Everything a launcher
/// needs that is the DAEMON's — where records go, where output goes, how a
/// process is started, where cowork's own binary is — is held here; everything
/// that is the SESSION's arrives per call.
public struct LauncherFactory: LauncherMaking {
  private let records: any RecordStoring
  private let output: any OutputStoring
  private let spawner: any ProcessSpawning
  private let workerRouting: [String: String]
  private let coworkExecutable: String
  private let workspaces: (any WorkspaceProvisioning)?
  private let identifying: any ProcessIdentifying
  /// Who ages transcripts when one of these launchers seals a dispatch. The
  /// retention is the DAEMON's, so it is held here rather than arriving per
  /// call; a caller composing a launcher of its own has none and sweeps nothing.
  private let sealObserver: (any OutputSealObserving)?
  /// The key configured secrets are committed to in a launch fingerprint. Held
  /// here so every launcher this factory makes measures the way the daemon's
  /// follow-up path does; the two disagreeing would refuse every follow-up.
  private let commitment: any ValueCommitting
  /// What each launcher's timeouts run on: the daemon's own clock.
  private let clock: any Clock<Duration>

  public init(
    records: any RecordStoring,
    output: any OutputStoring,
    spawner: any ProcessSpawning,
    coworkExecutable: String,
    clock: any Clock<Duration>,
    commitment: (any ValueCommitting)? = nil,
    workerRouting: [String: String] = [:],
    identifying: any ProcessIdentifying = SystemProcessIdentity(),
    workspaces: (any WorkspaceProvisioning)? = nil,
    sealObserver: (any OutputSealObserving)? = nil,
  ) {
    self.sealObserver = sealObserver
    self.commitment = commitment
      ?? RecordsRootCommitment(root: records.workspaceRoot?.deletingLastPathComponent())
    self.workerRouting = workerRouting
    self.workspaces = workspaces
    self.records = records
    self.output = output
    self.spawner = spawner
    self.coworkExecutable = coworkExecutable
    self.identifying = identifying
    self.clock = clock
  }

  public func launcher(
    for configuration: any ConfigurationDescribing, credentials: any Credentials,
  ) -> any Launching {
    let cli = Launcher(
      configuration: configuration,
      records: records,
      output: output,
      spawner: spawner,
      credentials: credentials,
      coworkExecutable: coworkExecutable,
      workerRouting: workerRouting,
      clock: clock,
      identifying: identifying,
      workspaces: workspaces,
      fingerprints: backendFingerprinter(resolving: credentials, committing: commitment),
      sealObserver: sealObserver,
    )
    return routedLauncher(
      configuration: configuration,
      cli: cli,
      provider: providerLauncher(
        configuration: configuration,
        relay: providerRelay(credentials: credentials),
        records: records,
        output: output,
        clock: clock,
      ),
    )
  }
}
