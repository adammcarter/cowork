import Testing
import TestSupport
@testable import CoworkWorkers

/// Cancelling a running launch stops the worker and ends the record as
/// cancelled, not failed.
@Suite("workers.launch.a-cancel-stops-the-worker-and-says-so")
struct ACancelStopsTheWorkerAndSaysSoTests {
  // @use-case:workers.launch.a-cancel-stops-the-worker-and-says-so#unit-tests.cancel-stops-the-worker-and-the-ending-is-cancelled
  @Test func `cancel stops the worker and the ending is cancelled`() async throws {
    let stage = LaunchStage(script: .init(lingers: .seconds(60)))
    let handle = try await stage.launch()
    await handle.cancel()
    let ending = try await handle.settled()
    #expect(ending.state == .cancelled)
    #expect(await stage.spawner.handles.first?.stopped == true)
    #expect(await stage.output.read(.stdout, of: stage.id).sealed)
  }

  // @use-case:end workers.launch.a-cancel-stops-the-worker-and-says-so#unit-tests.cancel-stops-the-worker-and-the-ending-is-cancelled

  // @use-case:workers.launch.a-cancel-stops-the-worker-and-says-so#unit-tests.cancelling-a-worker-that-has-already-ended-changes-nothing
  @Test func `cancelling a worker that has already ended changes nothing`() async throws {
    let stage = LaunchStage(script: .init(ending: .exited(3)))
    let handle = try await stage.launch()
    let first = try await handle.settled()
    await handle.cancel()
    #expect(try await handle.settled() == first)
    #expect(await stage.records.read(stage.id)?.state == .failed)
  }
  // @use-case:end workers.launch.a-cancel-stops-the-worker-and-says-so#unit-tests.cancelling-a-worker-that-has-already-ended-changes-nothing
}
