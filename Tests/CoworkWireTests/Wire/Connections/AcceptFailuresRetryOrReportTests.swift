//: @use-case:wire.connections.accept_failures_retry_or_report
import Darwin
import Testing
import TestSupport
@testable import CoworkWire

@Suite("wire.connections.accept_failures_retry_or_report")
struct AcceptFailuresRetryOrReportTests {
  @Test(arguments: [EMFILE, ENFILE, ENOMEM, ENOBUFS])
  func `resource failures pause then accept again`(_ code: Int32) async throws {
    let root = try TemporaryRoot()
    let pair = SocketPair()
    let clock = ManualClock()
    let calls = ScriptedAccept([.failed(code), .accepted(dup(pair.mine))])
    let listener = UnixListener(clock: clock, accepting: calls)
    try await listener.take(SocketAddress(forConfigurationAt: root.url.appending(path: "c").path()))
    let channels = await listener.connections()
    let received = Observed<Bool>()
    let reader = Task {
      for await channel in channels {
        await channel.letGo()
        await received.put(true)
      }
    }
    #expect(await eventually(within: .milliseconds(200)) { clock.sleeping == 1 })
    #expect(await calls.count == 1, "no busy loop while resources are exhausted")
    clock.advance(by: .seconds(1))
    #expect(await eventually(within: .milliseconds(200)) { await received.value == true })
    await listener.letGo()
    await reader.value
    #expect(await listener.refusal == nil)
  }

  @Test(arguments: [EBADF, EINVAL])
  func `fatal kernel accept errors finish with a named refusal`(_ code: Int32) async throws {
    let root = try TemporaryRoot()
    let listener = UnixListener(accepting: ScriptedAccept([.failed(code)]))
    try await listener.take(SocketAddress(forConfigurationAt: root.url.appending(path: "c").path()))
    for await channel in await listener.connections() {
      await channel.letGo()
    }
    #expect(await listener.refusal == .couldNotAccept(reason: String(cString: strerror(code))))
    await listener.letGo()
  }

  @Test func `an interrupted accept retries without waiting for socket readiness`() async throws {
    let root = try TemporaryRoot()
    let pair = SocketPair()
    let clock = ManualClock()
    let calls = ScriptedAccept([.failed(EINTR), .accepted(dup(pair.mine))])
    let listener = UnixListener(clock: clock, accepting: calls)
    try await listener.take(SocketAddress(forConfigurationAt: root.url.appending(path: "c").path()))
    let received = Observed<Bool>()
    let reader = Task {
      for await channel in await listener.connections() {
        await channel.letGo()
        await received.put(true)
      }
    }
    #expect(await eventually(within: .milliseconds(200)) { await received.value == true })
    #expect(clock.sleeping == 0)
    await listener.letGo()
    await reader.value
  }

  @Test func `release joins a resource pause without advancing its clock`() async throws {
    let root = try TemporaryRoot()
    let clock = ManualClock()
    let listener = UnixListener(clock: clock, accepting: ScriptedAccept([.failed(EMFILE)]))
    try await listener.take(SocketAddress(forConfigurationAt: root.url.appending(path: "c").path()))
    _ = await listener.connections()
    #expect(await eventually(within: .milliseconds(200)) { clock.sleeping == 1 })
    await listener.letGo()
    #expect(clock.sleeping == 0)
  }
}

//: @use-case:end wire.connections.accept_failures_retry_or_report
