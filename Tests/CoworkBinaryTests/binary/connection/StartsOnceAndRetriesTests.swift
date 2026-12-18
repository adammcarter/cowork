import CoworkDaemon
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.connection.starts-once-and-retries")
struct StartsOnceAndRetriesTests {
  // @use-case:binary.connection.starts-once-and-retries#unit-tests.starts-once
  @Test func `starts once`() async throws {
    let host = MockBinaryConnection(absences: 2)
    let hello = Introduction().hello(recordsPath: "/records", configurationPath: "/config")
    let client = try await SessionConnector(host: host, delay: .zero, attempts: 5).connect(hello)
    #expect(await host.starts == 1)
    #expect(await host.daemon.hellos == [hello])
    await client.close()
  }

  // @use-case:end binary.connection.starts-once-and-retries#unit-tests.starts-once

  // @use-case:binary.connection.starts-once-and-retries#unit-tests.refusal-keeps-status
  @Test func `refusal keeps status`() async {
    let host = MockBinaryConnection(greeting: .refused(message: "bad config", status: 78))
    do {
      _ = try await SessionConnector(host: host, delay: .zero, attempts: 2)
        .connect(Introduction().hello(recordsPath: "/records", configurationPath: "/config"))
      Issue.record("refusal accepted")
    } catch { #expect((error as? BinaryFailure)?.status == 78) }
  }

  // @use-case:end binary.connection.starts-once-and-retries#unit-tests.refusal-keeps-status

  // @use-case:binary.connection.starts-once-and-retries#unit-tests.retirement-reconnects
  @Test func `retirement reconnects`() async throws {
    let host = MockBinaryConnection(greetings: [.retiring(reason: "new build")])
    let hello = ToolsRig.hello
    let client = try await SessionConnector(host: host, delay: .zero, attempts: 3).connect(hello)
    #expect(await host.daemon.hellos == [hello])
    #expect(await host.starts == 0)
    await client.close()
  }

  // @use-case:end binary.connection.starts-once-and-retries#unit-tests.retirement-reconnects

  // @use-case:binary.connection.starts-once-and-retries#unit-tests.startup-failure
  @Test(arguments: [Int32(74), 78]) func `startup failure`(status: Int32) async {
    let host = MockBinaryConnection(absences: 10, exitStatus: status)
    do {
      _ = try await SessionConnector(host: host, delay: .zero, attempts: 3).connect(ToolsRig.hello)
      Issue.record("startup failure accepted")
    } catch { #expect((error as? BinaryFailure)?.status == status) }
    #expect(await host.starts == 1)
  }

  // @use-case:end binary.connection.starts-once-and-retries#unit-tests.startup-failure

  // @use-case:binary.connection.starts-once-and-retries#unit-tests.unavailable-is-bounded
  @Test func `unavailable is bounded`() async {
    let host = MockBinaryConnection(absences: 10)
    do {
      _ = try await SessionConnector(host: host, delay: .zero, attempts: 2).connect(ToolsRig.hello)
      Issue.record("unavailable accepted")
    } catch { #expect((error as? BinaryFailure)?.status == 69) }
    #expect(await host.starts == 1)
  }

  // @use-case:end binary.connection.starts-once-and-retries#unit-tests.unavailable-is-bounded

  // @use-case:binary.connection.starts-once-and-retries#unit-tests.concurrent-sessions-remain-independent
  @Test(.soak) func `concurrent sessions remain independent`() async throws {
    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0 ..< 128 {
        group.addTask {
          let host = MockBinaryConnection(absences: 2)
          let client = try await SessionConnector(host: host, delay: .zero, attempts: 5)
            .connect(ToolsRig.hello)
          #expect(await host.starts == 1)
          await client.close()
        }
      }
      try await group.waitForAll()
    }
  }
  // @use-case:end binary.connection.starts-once-and-retries#unit-tests.concurrent-sessions-remain-independent
}
