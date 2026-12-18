import CoworkConfig
import CoworkDaemon
import CoworkRecords
import CoworkTransport
import CoworkWorkers

/// The production launcher and spawner, with only the predecessor's crash point held.
public actor MockInterruptedLaunchers: LauncherMaking, Launching, ProcessSpawning {
  private let owner: MockInterruptedStorage
  private let files: any LaunchFileWriting
  private let stops: Bool
  private let duringStop: Bool
  public private(set) var processes: [any ProcessHandle] = []

  public init(
    owner: MockInterruptedStorage,
    files: any LaunchFileWriting,
    stops: Bool,
    duringStop: Bool,
  ) {
    self.owner = owner
    self.files = files
    self.stops = stops
    self.duringStop = duringStop
  }

  public func launcher(
    for configuration: any ConfigurationDescribing,
    credentials: any Credentials,
  ) -> any Launching {
    self
  }

  public func launch(
    _ request: LaunchRequest,
    as row: String,
  ) async throws(LaunchRefusal) -> any LaunchHandle {
    let script = stops
      ? "trap '' TERM; echo ready; /bin/sleep 600 & wait"
      : "echo ready; /bin/sleep 0.05; echo done"
    var cli = CLI(
      executable: "/bin/sh",
      args: ["-c", script, "{task}"],
      taskDelivery: .argv,
      output: .raw,
      verdict: .exitCode,
    )
    cli.mcpArgs = ["--mcp-config", "{mcp_config}"]
    let launcher = Launcher(
      configuration: Configuration(
        schemaVersion: 1,
        general: General(attachment: .detached),
        clis: [row: cli],
        servers: ["proof": ToolServer(command: "/unused")],
      ),
      records: owner,
      output: owner,
      spawner: self,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/cowork",
      files: files,
      clock: ManualClock(),
    )
    return try await launcher.launch(request, as: row)
  }

  public func spawn(_ spec: ProcessSpec) async throws(SpawnFailure) -> any ProcessHandle {
    let process = try await ProcessSpawner().spawn(spec)
    processes.append(process)
    return MockInterruptedProcess(process, owner: owner, duringStop: duringStop)
  }
}
