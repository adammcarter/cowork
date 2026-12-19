import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation

/// An explicitly detached launch through the real launcher and real file
/// stores, with the worker a fake: the test writes to the kept streams the
/// spec carries, as the kernel would for a real detached worker, and turns
/// the clock to let it exit. A real detached worker's session and kernel
/// redirection are proven by scripts/tests/detached-journey.py.
public struct DetachedStage: Sendable {
  public let root: TemporaryRoot
  public let records: FileRecordStore
  public let output: FileOutputStore
  public let id = RecordStage.mint(seed: 901)
  public let launcher: Launcher
  public let spawner: MockSpawner
  public let clock = ManualClock()

  public init(
    root suppliedRoot: TemporaryRoot? = nil,
    ceilings: OutputCeilings = .none,
    credential: CredentialReference? = nil,
    shell: [String: String] = [:],
  ) throws {
    root = try suppliedRoot ?? TemporaryRoot()
    records = FileRecordStore(root: root.url)
    output = FileOutputStore(root: root.url, ceilings: ceilings)
    spawner = MockSpawner(
      fallback: MockSpawner.Script(ending: .exited(0), lingers: Self.runs),
      clock: clock,
    )
    var row = LaunchStage.minimalRow()
    row.executable = "/bin/sh"
    row.args = ["-c", "unused"]
    row.taskDelivery = .stdinRaw
    row.credential = credential
    launcher = Launcher(
      configuration: MockScriptedConfiguration.oneRow(row),
      records: records,
      output: output,
      spawner: spawner,
      credentials: EnvironmentCredentials(shell),
      coworkExecutable: "/unused",
      clock: ManualClock(),
    )
  }

  public func launch(task: String = "task 雪\n$(not code)") async throws -> any LaunchHandle {
    try await launcher.launch(LaunchRequest(
      id: id,
      intent: "detached proof",
      origin: Origin(session: "detached"),
      invocation: InvocationRequest(task: task),
      workers: .detached,
    ), as: "c")
  }

  /// The kept streams the launch handed the worker, once it has been started.
  public func worker() async -> KernelStreams? {
    await spawner.spawned()
    return await spawner.specs.first?.kernelStreams
  }

  /// The worker exits 0: the dial is turned past how long it runs.
  public func exit() async {
    await clock.advance(by: Self.runs, onceParked: 1)
  }

  public func stream(_ name: String) -> URL {
    root.url.appending(path: "dispatches/\(id.value)/\(name).log")
  }

  private static let runs: Duration = .seconds(1)
}
