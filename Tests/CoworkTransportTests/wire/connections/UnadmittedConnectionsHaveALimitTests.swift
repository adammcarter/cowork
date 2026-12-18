import Darwin
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("wire.connections.unadmitted-connections-have-a-limit", .timeLimit(.minutes(1)))
struct UnadmittedConnectionsHaveALimitTests {
  // @use-case:wire.connections.unadmitted-connections-have-a-limit#unit-tests.slots-survive-the-acceptor-stream-handoff
  @Test(arguments: [
    0,
    1,
    3,
  ])
  func `slots survive the acceptor stream handoff`(_ limit: Int) async throws {
    let root = try TemporaryRoot()
    let pair = SocketPair()
    let calls = MockCountedAccept(over: MockScriptedAccept(
      (0 ... limit).map { _ in .accepted(dup(pair.mine)) },
    ))
    let listener = UnixListener(accepting: calls, admissionLimit: limit)
    let acceptor = try SocketAcceptor(
      at: SocketAddress(forConfigurationAt: root.url.appending(path: "c").path()),
      over: listener,
    )
    let arrivals = await acceptor.arrivals()
    // The call after the last scripted arrival is asked for only once that
    // arrival has been queued or refused.
    await calls.begun(limit + 2)
    try #require(calls.count >= limit + 2)
    #expect(await listener.refusedConnectionCount == 1)
    #expect(await listener.pendingAdmissionCount == limit)
    #expect(await listener.connectionRefusal == .theAdmissionQueueIsFull(limit: limit, count: 1))
    let note = await listener.connectionRefusal
    #expect(await acceptor.connectionRefusal == note)
    await acceptor.release()
    var count = 0
    for await session in arrivals {
      count += 1
      await session.close()
    }
    #expect(count == limit)
    #expect(await listener.pendingAdmissionCount == 0)
  }

  // @use-case:end wire.connections.unadmitted-connections-have-a-limit#unit-tests.slots-survive-the-acceptor-stream-handoff

  // @use-case:wire.connections.unadmitted-connections-have-a-limit#unit-tests.greeting-and-closure-each-release-their-slot-only-once
  @Test func `greeting and closure each release their slot only once`() async throws {
    let root = try TemporaryRoot()
    let pair = SocketPair()
    let listener = UnixListener(
      accepting: MockScriptedAccept([
        .accepted(dup(pair.mine)),
      ]),
      admissionLimit: 1,
    )
    try await listener.take(SocketAddress(forConfigurationAt: root.url.appending(path: "c").path()))
    var iterator = await listener.connections().makeAsyncIterator()
    let channel = try #require(await iterator.next())
    #expect(await listener.pendingAdmissionCount == 1)
    let session = SocketSession(
      over: channel,
      clock: ManualClock(),
      failures: MemoryFailureReporter(),
    )
    await session.say(.serving(notes: [], resuming: []))
    #expect(await listener.pendingAdmissionCount == 0)
    await session.close()
    await session.close()
    #expect(await listener.pendingAdmissionCount == 0)
    await listener.letGo()
  }

  // @use-case:end wire.connections.unadmitted-connections-have-a-limit#unit-tests.greeting-and-closure-each-release-their-slot-only-once

  // @use-case:wire.connections.unadmitted-connections-have-a-limit#unit-tests.a-refused-greeting-holds-its-slot-until-close
  @Test func `a refused greeting holds its slot until close`() async throws {
    let root = try TemporaryRoot()
    let pair = SocketPair()
    let listener = UnixListener(
      accepting: MockScriptedAccept([
        .accepted(dup(pair.mine)),
      ]),
      admissionLimit: 1,
    )
    try await listener.take(SocketAddress(forConfigurationAt: root.url.appending(path: "c").path()))
    var iterator = await listener.connections().makeAsyncIterator()
    let channel = try #require(await iterator.next())
    let session = SocketSession(
      over: channel,
      clock: ManualClock(),
      failures: MemoryFailureReporter(),
    )
    await session.say(.refused(message: "no", status: 78))
    #expect(await listener.pendingAdmissionCount == 1)
    await session.close()
    #expect(await listener.pendingAdmissionCount == 0)
    await listener.letGo()
  }

  // @use-case:end wire.connections.unadmitted-connections-have-a-limit#unit-tests.a-refused-greeting-holds-its-slot-until-close

  // @use-case:wire.connections.unadmitted-connections-have-a-limit#unit-tests.a-released-slot-accepts-the-next-connection
  @Test func `a released slot accepts the next connection`() async throws {
    let root = try TemporaryRoot()
    let pair = SocketPair()
    let clock = ManualClock()
    let calls = MockScriptedAccept([
      .accepted(dup(pair.mine)),
      .failed(EMFILE),
      .accepted(dup(pair.mine)),
    ])
    let listener = UnixListener(clock: clock, accepting: calls, admissionLimit: 1)
    try await listener.take(SocketAddress(forConfigurationAt: root.url.appending(path: "c").path()))
    var iterator = await listener.connections().makeAsyncIterator()
    let first = try #require(await iterator.next())
    await clock.parked(atLeast: 1)
    try #require(clock.sleeping == 1)
    await first.letGo()
    clock.advance(by: .seconds(1))
    let second = try #require(await iterator.next())
    #expect(await listener.pendingAdmissionCount == 1)
    #expect(await listener.refusedConnectionCount == 0)
    await second.letGo()
    await listener.letGo()
  }

  // @use-case:end wire.connections.unadmitted-connections-have-a-limit#unit-tests.a-released-slot-accepts-the-next-connection

  // @use-case:wire.connections.unadmitted-connections-have-a-limit#unit-tests.a-thousand-arrivals-retain-only-the-default-admission-allowance
  @Test(.soak) func `a thousand arrivals retain only the default admission allowance`(
  ) async throws {
    let root = try TemporaryRoot()
    let pair = SocketPair()
    let flood = MockFloodingAccept(duplicating: pair.mine, count: 1024)
    let calls = MockCountedAccept(over: flood)
    let listener = UnixListener(accepting: calls)
    try await listener.take(SocketAddress(forConfigurationAt: root.url.appending(path: "c").path()))
    let stream = await listener.connections()
    // The call after the flood's last arrival is asked for only once that
    // arrival has been queued or refused.
    await calls.begun(1025)
    try #require(calls.count >= 1025)
    #expect(await flood.count == 1024)
    #expect(await listener.refusedConnectionCount == 768)
    #expect(await listener.pendingAdmissionCount == 256)
    #expect(await listener.connectionRefusal == .theAdmissionQueueIsFull(limit: 256, count: 768))
    await listener.letGo()
    var drained = 0
    for await channel in stream {
      drained += 1
      await channel.letGo()
    }
    #expect(drained == 256)
    #expect(await listener.pendingAdmissionCount == 0)
    print("transport-admission-measurement accepted=1024 retained=256 refused=768 drained=256")
  }
  // @use-case:end wire.connections.unadmitted-connections-have-a-limit#unit-tests.a-thousand-arrivals-retain-only-the-default-admission-allowance
}
