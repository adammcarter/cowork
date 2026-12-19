import CoworkConfig
import CoworkContract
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
    clock: any Clock<Duration> = ManualClock(),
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

  /// Launches the row's session with the task "first", in `workspace` when
  /// one is given.
  public func launch(
    task: String = "first",
    workspace: String? = nil,
  ) async throws -> any LaunchHandle {
    try await launcher.launch(LaunchRequest(
      id: id,
      intent: "session driver",
      origin: Origin(session: "session"),
      invocation: InvocationRequest(task: task, workspace: workspace),
      conversation: .streamJSON,
    ), as: "c")
  }
}
