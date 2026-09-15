import CoworkBackends
import CoworkWorkers

public actor FakeBackendProgram: BackendProgramRunning {
  public private(set) var specs: [ProcessSpec] = []
  private let action: @Sendable (ProcessSpec) async throws -> BackendProgramResult
  public init(
    action: @escaping @Sendable (ProcessSpec) async throws -> BackendProgramResult = { _ in
      BackendFixtures.reply("")
    },
  ) {
    self.action = action
  }

  public func run(
    _ spec: ProcessSpec,
    mode: BackendProgramMode,
    within: Duration,
    bytes: Int,
  ) async throws -> BackendProgramResult {
    specs.append(spec)
    return try await action(spec)
  }
}
