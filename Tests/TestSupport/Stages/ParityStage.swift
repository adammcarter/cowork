import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation

/// A real launcher with a deterministic process stream and bounded fake storage.
public struct ParityStage: Sendable {
  public let id: DispatchID
  public let records = MemoryRecordStore()
  public let output: MemoryOutputStore
  public let launcher: Launcher

  public init(
    row: CLI = LaunchStage.minimalRow(),
    events: [ProcessEvent],
    shell: [String: String] = [:],
    ceiling: Int? = nil,
  ) throws {
    var random = SeededGenerator(seed: 42)
    id = DispatchID(
      minting: &random,
      at: 42,
    )
    output = try MemoryOutputStore(
      records: records,
      ceilings: OutputCeilings(
        liveBytesPerSource: ceiling,
      ),
    )
    launcher = Launcher(
      configuration: MockScriptedConfiguration.oneRow(row),
      records: records,
      output: output,
      spawner: MockChunkedProcess(events),
      credentials: EnvironmentCredentials(shell),
      coworkExecutable: "/unused",
      files: MemoryLaunchFiles(),
      clock: ManualClock(),
      identifying: MockStatedProcessIdentity(nil),
    )
  }

  public func run(task: String = "brief") async throws -> Ending {
    let request = LaunchRequest(
      id: id,
      intent: "parity",
      origin: Origin(session: "s_parity"),
      invocation: InvocationRequest(task: task),
    )
    return try await launcher.launch(
      request,
      as: "c",
    ).settled()
  }
}
