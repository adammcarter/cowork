import Darwin
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("wire.connections.accept-failures-retry-or-report", .timeLimit(.minutes(1)))
struct AcceptFailuresRetryOrReportTests {
  // @use-case:wire.connections.accept-failures-retry-or-report#unit-tests.resource-failures-pause-then-accept-again
  @Test(arguments: [EMFILE, ENFILE, ENOMEM, ENOBUFS])
  func `resource failures pause then accept again`(_ code: Int32) async throws {
    let root = try TemporaryRoot()
    let pair = SocketPair()
    let clock = ManualClock()
    let calls = MockScriptedAccept([.failed(code), .accepted(dup(pair.mine))])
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
    await clock.parked(atLeast: 1)
    try #require(clock.sleeping == 1)
    #expect(await calls.count == 1, "no busy loop while resources are exhausted")
    clock.advance(by: .seconds(1))
    #expect(await received.until { $0.value == true })
    await listener.letGo()
    await reader.value
    #expect(await listener.refusal == nil)
  }

  // @use-case:end wire.connections.accept-failures-retry-or-report#unit-tests.resource-failures-pause-then-accept-again

  // @use-case:wire.connections.accept-failures-retry-or-report#unit-tests.fatal-kernel-accept-errors-finish-with-a-named-refusal
  @Test(arguments: [EBADF, EINVAL])
  func `fatal kernel accept errors finish with a named refusal`(_ code: Int32) async throws {
    let root = try TemporaryRoot()
    let listener = UnixListener(accepting: MockScriptedAccept([.failed(code)]))
    try await listener.take(SocketAddress(forConfigurationAt: root.url.appending(path: "c").path()))
    for await channel in await listener.connections() {
      await channel.letGo()
    }
    #expect(await listener.refusal == .couldNotAccept(reason: String(cString: strerror(code))))
    await listener.letGo()
  }

  // @use-case:end wire.connections.accept-failures-retry-or-report#unit-tests.fatal-kernel-accept-errors-finish-with-a-named-refusal

  // @use-case:wire.connections.accept-failures-retry-or-report#unit-tests.an-interrupted-accept-retries-without-waiting-for-socket-readiness
  @Test func `an interrupted accept retries without waiting for socket readiness`() async throws {
    let root = try TemporaryRoot()
    let pair = SocketPair()
    let clock = ManualClock()
    let calls = MockScriptedAccept([.failed(EINTR), .accepted(dup(pair.mine))])
    let listener = UnixListener(clock: clock, accepting: calls)
    try await listener.take(SocketAddress(forConfigurationAt: root.url.appending(path: "c").path()))
    let received = Observed<Bool>()
    let reader = Task {
      for await channel in await listener.connections() {
        await channel.letGo()
        await received.put(true)
      }
    }
    #expect(await received.until { $0.value == true })
    #expect(clock.sleeping == 0)
    await listener.letGo()
    await reader.value
  }

  // @use-case:end wire.connections.accept-failures-retry-or-report#unit-tests.an-interrupted-accept-retries-without-waiting-for-socket-readiness

  // @use-case:wire.connections.accept-failures-retry-or-report#unit-tests.release-joins-a-resource-pause-without-advancing-its-clock
  @Test func `release joins a resource pause without advancing its clock`() async throws {
    let root = try TemporaryRoot()
    let clock = ManualClock()
    let listener = UnixListener(clock: clock, accepting: MockScriptedAccept([.failed(EMFILE)]))
    try await listener.take(SocketAddress(forConfigurationAt: root.url.appending(path: "c").path()))
    _ = await listener.connections()
    await clock.parked(atLeast: 1)
    try #require(clock.sleeping == 1)
    await listener.letGo()
    #expect(clock.sleeping == 0)
  }
  // @use-case:end wire.connections.accept-failures-retry-or-report#unit-tests.release-joins-a-resource-pause-without-advancing-its-clock
}
