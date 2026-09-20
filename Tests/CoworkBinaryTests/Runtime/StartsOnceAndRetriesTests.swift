import CoworkDaemon

//: @use-case:binary.connection.starts_once_and_retries
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.connection.starts_once_and_retries")
struct StartsOnceAndRetriesTests {
  @Test func `starts once`() async throws {
    let host = FakeBinaryConnection(absences: 2)
    let hello = Introduction().hello(recordsPath: "/records", configurationPath: "/config")
    let client = try await SessionConnector(host: host, delay: .zero, attempts: 5).connect(hello)
    #expect(await host.starts == 1)
    #expect(await host.daemon.hellos == [hello])
    await client.close()
  }

  @Test func `refusal keeps status`() async {
    let host = FakeBinaryConnection(greeting: .refused(message: "bad config", status: 78))
    do {
      _ = try await SessionConnector(host: host, delay: .zero, attempts: 2)
        .connect(Introduction().hello(recordsPath: "/records", configurationPath: "/config"))
      Issue.record("refusal accepted")
    } catch { #expect((error as? BinaryFailure)?.status == 78) }
  }

  @Test func `retirement reconnects`() async throws {
    let host = FakeBinaryConnection(greetings: [.retiring(reason: "new build")])
    let hello = ToolsRig.hello
    let client = try await SessionConnector(host: host, delay: .zero, attempts: 3).connect(hello)
    #expect(await host.daemon.hellos == [hello])
    #expect(await host.starts == 0)
    await client.close()
  }

  @Test(arguments: [Int32(74), 78]) func `startup failure`(status: Int32) async {
    let host = FakeBinaryConnection(absences: 10, exitStatus: status)
    do {
      _ = try await SessionConnector(host: host, delay: .zero, attempts: 3).connect(ToolsRig.hello)
      Issue.record("startup failure accepted")
    } catch { #expect((error as? BinaryFailure)?.status == status) }
    #expect(await host.starts == 1)
  }

  @Test func `unavailable is bounded`() async {
    let host = FakeBinaryConnection(absences: 10)
    do {
      _ = try await SessionConnector(host: host, delay: .zero, attempts: 2).connect(ToolsRig.hello)
      Issue.record("unavailable accepted")
    } catch { #expect((error as? BinaryFailure)?.status == 69) }
    #expect(await host.starts == 1)
  }

  @Test(.soak) func `concurrent sessions remain independent`() async throws {
    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0 ..< 128 {
        group.addTask {
          let host = FakeBinaryConnection(absences: 2)
          let client = try await SessionConnector(host: host, delay: .zero, attempts: 5)
            .connect(ToolsRig.hello)
          #expect(await host.starts == 1)
          await client.close()
        }
      }
      try await group.waitForAll()
    }
  }
}

//: @use-case:end binary.connection.starts_once_and_retries
