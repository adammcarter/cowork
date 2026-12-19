import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation

/// Real dispatch files and an injectable worker transport, all under a disposable root.
/// The worker is a fake unless a test hands it a spawner, and the clock is one
/// nobody turns unless the test does.
public struct DriverWorkerRig: Sendable {
  public let root: TemporaryRoot
  public let records: FileRecordStore
  public let output: FileOutputStore
  public let launcher: Launcher
  public let id = DaemonStage.id(81)

  public init(
    row: CLI,
    spawner: any ProcessSpawning = MockProgramSpawner(),
    clock: any Clock<Duration> = ManualClock(),
  ) throws {
    root = try TemporaryRoot()
    records = FileRecordStore(root: root.url)
    output = FileOutputStore(root: root.url)
    launcher = Launcher(
      configuration: MockScriptedConfiguration.oneRow(row),
      records: records,
      output: output,
      spawner: spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/unused",
      clock: clock,
      identifying: MockStatedProcessIdentity(nil),
    )
  }

  public func launch() async throws -> any LaunchHandle {
    try await launcher.launch(LaunchRequest(
      id: id,
      intent: "driver",
      origin: Origin(session: "test"),
      invocation: InvocationRequest(task: "first 雪\nline", workspace: root.url.path),
      conversation: .streamJSON,
    ), as: "c")
  }
}
