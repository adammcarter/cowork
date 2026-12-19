import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation

/// Everything a launcher test needs, in memory: a configuration with one row,
/// the memory stores, a fake spawner and a fake file writer. Every seam is a
/// fake; nothing touches a process or a directory.
public struct LaunchStage: Sendable {
  public let launcher: Launcher
  public let records: MemoryRecordStore
  public let output: MemoryOutputStore
  public let spawner: MockSpawner
  public let files: MemoryLaunchFiles
  public let id: DispatchID

  /// - Parameters:
  ///   - row: the CLI row the launch runs as, stored under "c".
  ///   - script: what the fake worker does.
  ///   - servers: the [mcp.<name>] declarations.
  ///   - shell: the launcher's own environment, for credentials.
  ///   - clock: the clock timeouts run on.
  ///   - records: the ledger, when a test needs to hold it itself — a registry
  ///     waiting on this launch reads the same one the launcher writes.
  ///   - watching: whoever is told when a launch settles.
  public init(
    row: CLI = LaunchStage.minimalRow(),
    script: MockSpawner.Script = .init(),
    servers: [String: any ToolServerDescribing] = [:],
    providers: [String: any ProviderDescribing] = [:],
    shell: [String: String] = [:],
    credentials: (any Credentials)? = nil,
    clock: any Clock<Duration> = ManualClock(),
    records: MemoryRecordStore = MemoryRecordStore(),
    watching: (any SettlementWatching)? = nil,
    identifying: any ProcessIdentifying = MockStatedProcessIdentity(nil),
  ) {
    self.records = records
    output = MemoryOutputStore(records: records)
    spawner = MockSpawner(fallback: script, clock: clock)
    files = MemoryLaunchFiles()
    var random = SeededGenerator(seed: 1)
    id = DispatchID(minting: &random, at: 1)
    let configuration = Configuration(
      schemaVersion: 1,
      general: General(attachment: .detached),
      providers: providers,
      clis: ["c": row],
      servers: servers,
    )
    launcher = Launcher(
      configuration: configuration,
      records: records,
      output: output,
      spawner: spawner,
      credentials: credentials ?? EnvironmentCredentials(shell),
      coworkExecutable: "/opt/cowork",
      files: files,
      clock: clock,
      watching: watching,
      identifying: identifying,
    )
  }

  public static func minimalRow() -> CLI {
    CLI(
      executable: "/bin/c",
      args: ["-p", "{task}"],
      taskDelivery: .argv,
      output: .raw,
      verdict: .exitCode,
    )
  }

  public func request(
    task: String = "do the thing",
    model: String? = nil,
    workspace: String? = nil,
    toolServers: [ToolServerRequest] = [],
    standingText: String? = nil,
    provisioned: Bool = false,
    provider: String? = nil,
  ) -> LaunchRequest {
    LaunchRequest(
      id: id,
      intent: "Prove the launcher",
      origin: Origin(session: "s_1"),
      invocation: InvocationRequest(task: task, model: model, workspace: workspace),
      provider: provider,
      toolServers: toolServers,
      standingText: standingText,
      workspaceProvisioned: provisioned,
    )
  }

  public func launch(_ request: LaunchRequest? = nil) async throws(LaunchRefusal)
    -> any LaunchHandle
  {
    try await launcher.launch(request ?? self.request(), as: "c")
  }
}
