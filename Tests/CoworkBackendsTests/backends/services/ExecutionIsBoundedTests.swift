import CoworkBackends
import CoworkConfig
import CoworkContract
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("backends.services.execution-is-bounded", .timeLimit(.minutes(1)))
struct ExecutionIsBoundedTests {
  // @use-case:backends.services.execution-is-bounded#unit-tests.output-limit
  @Test(arguments: [
    WorkerStream.stdout,
    .stderr,
  ]) func `output limit`(stream: WorkerStream) async {
    let said = Data("12345".utf8)
    let spawner = MockSpawner(
      fallback: stream == .stdout ? .init(stdout: said) : .init(stderr: said),
    )
    await #expect(throws: BackendFailure.responseTooLarge) {
      try await runner(spawner).run(
        Self.program,
        mode: .printed,
        within: .seconds(30),
        bytes: 4,
      )
    }
  }

  // @use-case:end backends.services.execution-is-bounded#unit-tests.output-limit

  // @use-case:backends.services.execution-is-bounded#unit-tests.exact-limit
  @Test func `exact limit`() async throws {
    let spawner = MockSpawner(fallback: .init(stdout: Data("1234".utf8)))
    let result = try await runner(spawner).run(
      Self.program,
      mode: .printed,
      within: .seconds(30),
      bytes: 4,
    )
    #expect(result.output == Data("1234".utf8))
    #expect(result.ending == "exit:0")
  }

  // @use-case:end backends.services.execution-is-bounded#unit-tests.exact-limit

  // @use-case:backends.services.execution-is-bounded#unit-tests.timeout
  @Test func timeout() async throws {
    let clock = ManualClock()
    let spawner = MockSpawner(fallback: .init(lingers: .seconds(30)))
    async let running = runner(spawner, clock: clock).run(
      Self.program,
      mode: .printed,
      within: .milliseconds(30),
      bytes: 1024,
    )
    // The deadline parks as the run begins, before the process is spawned:
    // a bound falling due then ends a run that never started a process, and
    // this test is about stopping the one that did.
    try #require(await spawner.until { $0.handles.count == 1 })
    await clock.advance(by: .milliseconds(30), onceParked: 1)
    do {
      _ = try await running
      Issue.record("The run outlived its bound")
    } catch {
      #expect(error as? BackendFailure == .timeout)
    }
    let handle = try #require(await spawner.handles.first)
    #expect(handle.stopped)
  }

  // @use-case:end backends.services.execution-is-bounded#unit-tests.timeout

  // @use-case:backends.services.execution-is-bounded#unit-tests.fake-clock
  @Test func `fake clock`() async throws {
    let clock = ManualClock()
    let spawner = MockSpawner(fallback: .init(lingers: .seconds(30)))
    async let running = runner(spawner, clock: clock).run(
      Self.program,
      mode: .printed,
      within: .seconds(20),
      bytes: 1024,
    )
    try #require(await spawner.until { $0.handles.count == 1 })
    let handle = try #require(await spawner.handles.first)
    await clock.advance(by: .seconds(19), onceParked: 1)
    // A second short of the bound the deadline is still parked and the
    // process still running: turning the dial woke nobody.
    #expect(clock.sleeping == 1)
    #expect(!handle.stopped)
    clock.advance(by: .seconds(1))
    do {
      _ = try await running
      Issue.record("The run outlived its bound")
    } catch {
      #expect(error as? BackendFailure == .timeout)
    }
    #expect(handle.stopped)
  }

  // @use-case:end backends.services.execution-is-bounded#unit-tests.fake-clock

  // @use-case:backends.services.execution-is-bounded#unit-tests.fake-process-stops-on-overflow
  @Test func `fake process stops on overflow`() async {
    let spawner = MockSpawner(fallback: .init(stdout: Data("12345".utf8)))
    await #expect(throws: BackendFailure.responseTooLarge) {
      try await runner(spawner).run(
        Self.program,
        mode: .printed,
        within: .seconds(1),
        bytes: 4,
      )
    }
    #expect(await spawner.handles.first?.stopped == true)
  }

  // @use-case:end backends.services.execution-is-bounded#unit-tests.fake-process-stops-on-overflow

  // @use-case:backends.services.execution-is-bounded#unit-tests.cancelled-process-stops
  @Test func `cancelled process stops`() async throws {
    let spawner = MockSpawner(fallback: .init(lingers: .seconds(30)))
    let task = Task {
      try await runner(spawner).run(
        Self.program,
        mode: .printed,
        within: .seconds(20),
        bytes: 1024,
      )
    }
    try #require(await spawner.until { $0.handles.count == 1 })
    task.cancel()
    await #expect(throws: BackendFailure.cancelled) { try await task.value }
    #expect(await spawner.handles.first?.stopped == true)
  }

  // @use-case:end backends.services.execution-is-bounded#unit-tests.cancelled-process-stops

  // @use-case:backends.services.execution-is-bounded#unit-tests.not-started
  @Test func `not started`() async {
    let spawner = MockSpawner(
      fallback: .init(refusal: .noSuchExecutable("/does/not/exist")),
    )
    await #expect(throws: BackendFailure.notStarted) {
      try await runner(spawner).run(
        ProcessSpec(
          executable: "/does/not/exist",
          arguments: [],
          environment: [:],
        ),
        mode: .printed,
        within: .seconds(1),
        bytes: 1024,
      )
    }
    #expect(await spawner.handles.isEmpty)
  }

  // @use-case:end backends.services.execution-is-bounded#unit-tests.not-started

  // @use-case:backends.services.execution-is-bounded#unit-tests.http-deadline-and-bytes
  @Test func `http deadline and bytes`() async throws {
    let clock = ManualClock()
    let slow = MockCatalogueHTTP { _ in
      await Tally.untilCancelled()
      throw CancellationError()
    }
    let service = backendServices(
      http: slow,
      credentials: EnvironmentCredentials([:]),
      clock: clock,
      bounds: BackendBounds(httpTime: .milliseconds(10)),
    )
    async let listing = service.models(BackendFixtures.provider(), backend: "p")
    // Two deadlines park: the listing's own and the request's. Only the
    // request's falls due at ten milliseconds.
    await clock.advance(by: .milliseconds(10), onceParked: 2)
    #expect(try await listing.first?.fault == .timeout)
    let large = MockCatalogueHTTP { _ in CatalogueHTTPReply(
      status: 200,
      body: Data(repeating: 32, count: 5),
    ) }
    let bounded = backendServices(
      http: large,
      credentials: EnvironmentCredentials([:]),
      clock: ManualClock(),
      bounds: BackendBounds(outputBytes: 4),
    )
    #expect(try await bounded.models(BackendFixtures.provider(), backend: "p").first?
      .fault == .responseTooLarge)
  }

  // @use-case:end backends.services.execution-is-bounded#unit-tests.http-deadline-and-bytes

  // @use-case:backends.services.execution-is-bounded#unit-tests.concurrent-processes
  @Test(.soak) func `concurrent processes`() async throws {
    let spawner = MockSpawner(fallback: .init(stdout: Data("bounded".utf8)))
    let runner = runner(spawner)
    try await withThrowingTaskGroup(of: Data.self) { group in
      for _ in 0 ..< 32 {
        group.addTask {
          try await runner.run(
            Self.program,
            mode: .printed,
            within: .seconds(5),
            bytes: 1024,
          ).output
        }
      }
      for try await data in group {
        #expect(data == Data("bounded".utf8))
      }
    }
    #expect(await spawner.handles.count == 32)
  }
  // @use-case:end backends.services.execution-is-bounded#unit-tests.concurrent-processes
}

private extension ExecutionIsBoundedTests {
  /// What every scripted run is launched as. The spawner never looks at it.
  static let program = ProcessSpec(
    executable: "/fake",
    arguments: [],
    environment: [:],
  )

  /// The runner over a scripted spawner, its deadlines on a dial nobody turns
  /// unless the test passes one it will.
  func runner(
    _ spawner: MockSpawner,
    clock: ManualClock = ManualClock(),
  ) -> any BackendProgramRunning {
    backendProgramRunner(spawner: spawner, clock: clock)
  }
}
