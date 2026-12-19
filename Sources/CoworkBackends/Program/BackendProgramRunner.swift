import CoworkContract
import CoworkWorkers
import Foundation

public func backendProgramRunner(
  spawner: any ProcessSpawning = ProcessSpawner(),
  clock: any Clock<Duration> = ContinuousClock(),
)
  -> any BackendProgramRunning
{
  BackendProgramRunner(spawner: spawner, clock: clock)
}

struct BackendProgramRunner: BackendProgramRunning {
  let spawner: any ProcessSpawning
  let clock: any Clock<Duration>

  func run(
    _ spec: ProcessSpec,
    mode: BackendProgramMode,
    within: Duration,
    bytes: Int,
  ) async throws -> BackendProgramResult {
    do {
      return try await BackendDeadline.run(clock: clock, within: within) {
        try Task.checkCancellation()
        let process: any ProcessHandle
        do { process = try await spawner.spawn(Self.prepared(spec, mode: mode)) } catch {
          throw BackendFailure.notStarted
        }
        do {
          let result = try await BackendProgramReading.read(process, mode: mode, limit: bytes)
          await process.stop(gracePeriod: .zero)
          try Task.checkCancellation()
          return result
        } catch {
          await process.stop(gracePeriod: .zero)
          throw error
        }
      }
    } catch is CancellationError { throw BackendFailure.cancelled }
  }

  private static func prepared(_ spec: ProcessSpec, mode: BackendProgramMode) -> ProcessSpec {
    ProcessSpec(
      executable: spec.executable,
      arguments: spec.arguments,
      environment: spec.environment,
      workingDirectory: spec.workingDirectory,
      stdin: mode == .rpc ? BackendRPC.initialize : spec.stdin,
      keepInputOpen: mode == .rpc,
    )
  }
}
