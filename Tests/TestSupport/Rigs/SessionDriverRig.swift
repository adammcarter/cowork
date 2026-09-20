import CoworkConfig
import CoworkRecords
import CoworkWorkers

/// Real engine paths with an injectable process boundary and clock.
public struct SessionDriverRig: Sendable {
  public let records = MemoryRecordStore()
  public let output: MemoryOutputStore
  public let launcher: Launcher
  public let id = DaemonStage.id(80)

  public init(
    row: CLI,
    spawner: any ProcessSpawning,
    clock: any Clock<Duration> = ContinuousClock(),
    homes: (any IsolatedHomeProviding)? = nil,
  ) {
    output = MemoryOutputStore(records: records)
    launcher = Launcher(
      configuration: MockScriptedConfiguration.oneRow(row),
      records: records,
      output: output,
      spawner: spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/unused",
      files: MemoryLaunchFiles(),
      clock: clock,
      identifying: MockStatedProcessIdentity(nil),
      homes: homes,
    )
  }

  public func launch() async throws -> any LaunchHandle {
    try await launcher.launch(LaunchRequest(
      id: id,
      intent: "session driver",
      origin: Origin(session: "session"),
      invocation: InvocationRequest(task: "first"),
      conversation: .streamJSON,
    ), as: "c")
  }
}
