import Testing
import TestSupport
@testable import CoworkWorkers

/// Past the row's timeout the worker is stopped and the record ends timed
/// out, naming the bound.
@Suite("workers.launch.a-timeout-stops-the-worker-and-says-so", .timeLimit(.minutes(1)))
struct ATimeoutStopsTheWorkerAndSaysSoTests {
  // @use-case:workers.launch.a-timeout-stops-the-worker-and-says-so#unit-tests.past-the-bound-the-worker-is-stopped-and-the-ending-is-timed-out-naming-the-bound
  @Test func `past the bound the worker is stopped and the ending is timed out, naming the bound`(
  ) async throws {
    let clock = ManualClock()
    var row = LaunchStage.minimalRow()
    row.timeoutSeconds = 1
    let stage = LaunchStage(row: row, script: .init(lingers: .seconds(60)), clock: clock)

    let run = try await stage.launch()
    // The bound and the worker's own linger are the two sleepers.
    await clock.advance(by: .milliseconds(999), onceParked: 2)
    let early = clock.sleeping
    clock.advance(by: .milliseconds(1))
    let ending = try await run.settled()

    #expect(early == 2, "nothing is stopped before the bound")
    #expect(ending.state == .timedOut)
    #expect(ending.reason?.contains("1") == true)
    #expect(await stage.spawner.handles.first?.stopped == true)
  }

  // @use-case:end workers.launch.a-timeout-stops-the-worker-and-says-so#unit-tests.past-the-bound-the-worker-is-stopped-and-the-ending-is-timed-out-naming-the-bound

  // @use-case:workers.launch.a-timeout-stops-the-worker-and-says-so#unit-tests.without-a-timeout-nothing-stops-a-lingering-worker
  @Test func `without a timeout nothing stops a lingering worker`() async throws {
    let clock = ManualClock()
    let stage = LaunchStage(script: .init(lingers: .seconds(2)), clock: clock)

    let run = try await stage.launch()
    await clock.advance(by: .seconds(2), onceParked: 1)
    let ending = try await run.settled()
    #expect(ending.state == .succeeded, "it ran to its own end")
    #expect(await stage.spawner.handles.first?.stopped == false)
  }

  // @use-case:end workers.launch.a-timeout-stops-the-worker-and-says-so#unit-tests.without-a-timeout-nothing-stops-a-lingering-worker

  // @use-case:workers.launch.a-timeout-stops-the-worker-and-says-so#unit-tests.a-worker-that-ends-before-the-bound-is-not-timed-out
  @Test func `a worker that ends before the bound is not timed out`() async throws {
    var row = LaunchStage.minimalRow()
    row.timeoutSeconds = 5
    let stage = LaunchStage(row: row, script: .init())
    let ending = try await (stage.launch()).settled()
    #expect(ending.state == .succeeded)
  }
  // @use-case:end workers.launch.a-timeout-stops-the-worker-and-says-so#unit-tests.a-worker-that-ends-before-the-bound-is-not-timed-out
}
