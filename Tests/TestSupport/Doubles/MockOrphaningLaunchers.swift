import CoworkConfig
import CoworkDaemon
import CoworkRecords
import CoworkTransport
import CoworkWorkers

/// Production Launcher and ProcessSpawner, with only the old daemon's event
/// delivery disconnected. The successor must settle what the predecessor cannot.
public actor MockOrphaningLaunchers: LauncherMaking, Launching, ProcessSpawning {
  private let script: String?
  private let records: any RecordStoring
  private let output: any OutputStoring
  public private(set) var processes: [any ProcessHandle] = []
  public private(set) var handles: [any LaunchHandle] = []

  public init(records: any RecordStoring, output: any OutputStoring, script: String? = nil) {
    self.records = records
    self.output = output
    self.script = script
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
    // The duration is this fixture's own argument, not the worker's brief:
    // cowork puts its denial rule in front of a task, and a sleep whose only
    // argument was the task would be handed prose instead of a number.
    let cli = CLI(
      executable: "/bin/sh",
      args: script.map { ["-c", $0] } ?? ["-c", "exec sleep \(request.invocation.task)"],
      taskDelivery: .stdinRaw,
      output: .raw,
      verdict: .exitCode,
    )
    let configuration = Configuration(
      schemaVersion: 1,
      general: General(attachment: .detached),
      clis: [row: cli],
    )
    let launcher = Launcher(
      configuration: configuration,
      records: records,
      output: output,
      spawner: self,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/cowork",
      files: MemoryLaunchFiles(),
      clock: ManualClock(),
    )
    let handle = try await launcher.launch(request, as: row)
    handles.append(handle)
    return handle
  }

  public func spawn(_ spec: ProcessSpec) async throws(SpawnFailure) -> any ProcessHandle {
    let process = try await ProcessSpawner().spawn(spec)
    processes.append(process)
    return MockUnobservedProcess(process)
  }
}
