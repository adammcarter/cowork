import CoworkBackends
import CoworkConfig
import CoworkDaemon
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("backends.services.execution-is-bounded")
struct ExecutionIsBoundedTests {
  // @use-case:backends.services.execution-is-bounded#unit-tests.output-limit
  @Test(arguments: [
    "printf 12345",
    "printf 12345 >&2",
  ]) func `output limit`(script: String) async {
    await #expect(throws: BackendFailure.responseTooLarge) {
      try await backendProgramRunner().run(
        ProcessSpec(
          executable: "/bin/sh",
          arguments: [
            "-c",
            script,
          ],
          environment: [:],
        ),
        mode: .printed,
        within: .seconds(30),
        bytes: 4,
      )
    }
  }

  // @use-case:end backends.services.execution-is-bounded#unit-tests.output-limit

  // @use-case:backends.services.execution-is-bounded#unit-tests.exact-limit
  @Test func `exact limit`() async throws {
    let result = try await backendProgramRunner().run(
      ProcessSpec(
        executable: "/bin/sh",
        arguments: [
          "-c",
          "printf 1234",
        ],
        environment: [:],
      ),
      mode: .printed,
      within: .seconds(30),
      bytes: 4,
    )
    #expect(result.output == Data("1234".utf8))
  }

  // @use-case:end backends.services.execution-is-bounded#unit-tests.exact-limit

  // @use-case:backends.services.execution-is-bounded#unit-tests.timeout
  @Test func timeout() async {
    await #expect(throws: BackendFailure.timeout) {
      try await backendProgramRunner().run(
        ProcessSpec(
          executable: "/bin/sh",
          arguments: [
            "-c",
            "sleep 30",
          ],
          environment: [:],
        ),
        mode: .printed,
        within: .milliseconds(30),
        bytes: 1024,
      )
    }
  }

  // @use-case:end backends.services.execution-is-bounded#unit-tests.timeout

  // @use-case:backends.services.execution-is-bounded#unit-tests.fake-clock
  @Test func `fake clock`() async throws {
    let clock = ManualClock()
    let task = Task {
      try await backendProgramRunner(clock: clock).run(
        ProcessSpec(
          executable: "/bin/sh",
          arguments: [
            "-c",
            "sleep 30",
          ],
          environment: [:],
        ),
        mode: .printed,
        within: .seconds(20),
        bytes: 1024,
      )
    }
    for _ in 0 ..< 10000 {
      if clock.sleeping > 0 {
        break
      }
      await Task.yield()
    }
    #expect(clock.sleeping > 0)
    clock.advance(by: .seconds(20))
    await #expect(throws: BackendFailure.timeout) { try await task.value }
  }

  // @use-case:end backends.services.execution-is-bounded#unit-tests.fake-clock

  // @use-case:backends.services.execution-is-bounded#unit-tests.fake-process-stops-on-overflow
  @Test func `fake process stops on overflow`() async {
    let spawner = MockSpawner(fallback: .init(stdout: Data("12345".utf8)))
    await #expect(throws: BackendFailure.responseTooLarge) {
      try await backendProgramRunner(spawner: spawner).run(
        ProcessSpec(
          executable: "/fake",
          arguments: [],
          environment: [:],
        ),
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
      try await backendProgramRunner(spawner: spawner).run(
        ProcessSpec(
          executable: "/fake",
          arguments: [],
          environment: [:],
        ),
        mode: .printed,
        within: .seconds(20),
        bytes: 1024,
      )
    }
    for _ in 0 ..< 10000 {
      if await !spawner.handles.isEmpty {
        break
      }
      await Task.yield()
    }
    task.cancel()
    await #expect(throws: BackendFailure.cancelled) { try await task.value }
    #expect(await spawner.handles.first?.stopped == true)
  }

  // @use-case:end backends.services.execution-is-bounded#unit-tests.cancelled-process-stops

  // @use-case:backends.services.execution-is-bounded#unit-tests.not-started
  @Test func `not started`() async {
    await #expect(throws: BackendFailure.notStarted) {
      try await backendProgramRunner().run(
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
  }

  // @use-case:end backends.services.execution-is-bounded#unit-tests.not-started

  // @use-case:backends.services.execution-is-bounded#unit-tests.http-deadline-and-bytes
  @Test func `http deadline and bytes`() async throws {
    let slow = MockCatalogueHTTP { _ in
      try await Task.sleep(for: .seconds(30))
      return CatalogueHTTPReply(status: 200, body: Data())
    }
    let service = backendServices(
      http: slow,
      credentials: EnvironmentCredentials([:]),
      bounds: BackendBounds(httpTime: .milliseconds(10)),
    )
    #expect(try await service.models(BackendFixtures.provider(), backend: "p").first?
      .fault == .timeout)
    let large = MockCatalogueHTTP { _ in CatalogueHTTPReply(
      status: 200,
      body: Data(repeating: 32, count: 5),
    ) }
    let bounded = backendServices(
      http: large,
      credentials: EnvironmentCredentials([:]),
      bounds: BackendBounds(outputBytes: 4),
    )
    #expect(try await bounded.models(BackendFixtures.provider(), backend: "p").first?
      .fault == .responseTooLarge)
  }

  // @use-case:end backends.services.execution-is-bounded#unit-tests.http-deadline-and-bytes

  // @use-case:backends.services.execution-is-bounded#unit-tests.concurrent-processes
  @Test(.soak) func `concurrent processes`() async throws {
    try await withThrowingTaskGroup(of: Data.self) { group in
      for _ in 0 ..< 32 {
        group.addTask {
          try await backendProgramRunner().run(
            ProcessSpec(
              executable: "/bin/sh",
              arguments: [
                "-c",
                "printf bounded",
              ],
              environment: [:],
            ),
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
  }
  // @use-case:end backends.services.execution-is-bounded#unit-tests.concurrent-processes
}
