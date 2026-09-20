import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Foundation

public struct DetachedStage: Sendable {
  public let root: TemporaryRoot
  public let records: FileRecordStore
  public let output: FileOutputStore
  public let id = WaitStage.mint(seed: 901)
  public let launcher: Launcher

  public init(
    script: String,
    root suppliedRoot: TemporaryRoot? = nil,
    ceilings: OutputCeilings = .none,
    credential: CredentialReference? = nil,
    shell: [String: String] = [:],
  ) throws {
    root = try suppliedRoot ?? TemporaryRoot()
    records = FileRecordStore(root: root.url)
    output = FileOutputStore(root: root.url, ceilings: ceilings)
    var row = LaunchStage.minimalRow()
    row.executable = "/bin/sh"
    row.args = ["-c", script]
    row.taskDelivery = .stdinRaw
    row.credential = credential
    launcher = Launcher(
      configuration: MockScriptedConfiguration.oneRow(row),
      records: records,
      output: output,
      spawner: ProcessSpawner(),
      credentials: EnvironmentCredentials(shell),
      coworkExecutable: "/unused",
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

  public func stream(_ name: String) -> URL {
    root.url.appending(path: "dispatches/\(id.value)/\(name).log")
  }
}
