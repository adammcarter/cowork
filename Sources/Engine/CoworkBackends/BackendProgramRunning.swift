import CoworkWorkers

/// Runs one bounded recipe. Implementations must cancel, stop the group and drain on every exit.
public protocol BackendProgramRunning: Sendable {
  func run(
    _ spec: ProcessSpec,
    mode: BackendProgramMode,
    within: Duration,
    bytes: Int,
  ) async throws -> BackendProgramResult
}
