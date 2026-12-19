import CoworkConfig
import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkTransport
import CoworkWorkers

/// The production launcher, with only the predecessor's crash point held and
/// its workers' pids in a `MockProcessTable` rather than the kernel.
///
/// The table-backed twin of `MockInterruptedLaunchers`: nothing it starts is
/// a real process, so a successor adopting, observing and killing the worker
/// does all of it through the same table.
public actor MockTabledLaunchers: LauncherMaking, Launching, ProcessSpawning, Changing {
  public nonisolated let changes = Tally()
  public private(set) var processes: [MockTabledProcess] = [] {
    didSet { changes.add("changed") }
  }

  private let owner: MockInterruptedStorage
  private let files: any LaunchFileWriting
  private let table: MockProcessTable
  private let stops: Bool
  private let duringStop: Bool

  public init(
    owner: MockInterruptedStorage,
    files: any LaunchFileWriting,
    processes table: MockProcessTable,
    stops: Bool,
    duringStop: Bool,
  ) {
    self.owner = owner
    self.files = files
    self.table = table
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
    var cli = CLI(
      executable: "/bin/worker",
      args: ["{task}"],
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
      // A dial nobody turns: no row here has a timeout to reach.
      clock: ManualClock(),
      identifying: table,
    )
    return try await launcher.launch(request, as: row)
  }

  public func spawn(_: ProcessSpec) async throws(SpawnFailure) -> any ProcessHandle {
    let process = MockTabledProcess(
      table.start(ignoresTerm: stops),
      processes: table,
      owner: owner,
      stops: stops,
      duringStop: duringStop,
    )
    processes.append(process)
    return process
  }
}
