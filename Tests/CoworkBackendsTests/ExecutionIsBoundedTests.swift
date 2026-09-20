//: @use-case:backends.services.execution_is_bounded
import CoworkBackends
import CoworkConfig
import CoworkDaemon
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("backends.services.execution_is_bounded")
struct ExecutionIsBoundedTests {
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

  @Test func `fake process stops on overflow`() async {
    let spawner = FakeSpawner(fallback: .init(stdout: Data("12345".utf8)))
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

  @Test func `cancelled process stops`() async throws {
    let spawner = FakeSpawner(fallback: .init(lingers: .seconds(30)))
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

  @Test func `http deadline and bytes`() async throws {
    let slow = FakeCatalogueHTTP { _ in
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
    let large = FakeCatalogueHTTP { _ in CatalogueHTTPReply(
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
}

//: @use-case:end backends.services.execution_is_bounded
