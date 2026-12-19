import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// One cowork is shared by every session on the machine. A way in that serves
/// them one at a time is a way in that makes the machine feel broken to
/// everybody but whoever got there first.
@Suite("wire.connections.many-connections-are-served-at-once", .timeLimit(.minutes(1)))
struct ManyConnectionsAreServedAtOnceTests {
  // @use-case:wire.connections.many-connections-are-served-at-once#unit-tests.twenty-real-connections-are-all-accepted-and-all-read
  @Test func `twenty real connections are all accepted and all read`() async throws {
    let root = try TemporaryRoot()
    let address = try SocketAddress(forConfigurationAt: root.configuration)
    let acceptor = SocketAcceptor(at: address, over: UnixListener())
    let arriving = await acceptor.arrivals()

    var callers: [Caller] = []
    for number in 1 ... 20 {
      let caller = try Caller(connectingTo: address)
      try await caller.say(StatedHello.line(StatedHello.says(
        session: "s_\(number)",
        pid: Int32(number),
      )))
      callers.append(caller)
    }

    var seen: Set<String> = []
    for await connection in arriving {
      guard let hello = try? await connection.hello() else { continue }
      seen.insert(hello.origin.session)
      await connection.close()
      if seen.count == 20 {
        break
      }
    }

    #expect(seen == Set((1 ... 20).map { "s_\($0)" }))
    await acceptor.release()
  }

  // @use-case:end wire.connections.many-connections-are-served-at-once#unit-tests.twenty-real-connections-are-all-accepted-and-all-read

  // @use-case:wire.connections.many-connections-are-served-at-once#unit-tests.a-connection-that-never-says-who-it-is-holds-up-nobody
  @Test func `a connection that never says who it is holds up nobody`() async throws {
    let root = try TemporaryRoot()
    let address = try SocketAddress(forConfigurationAt: root.configuration)
    let acceptor = SocketAcceptor(at: address, over: UnixListener())
    let arriving = await acceptor.arrivals()

    // Connected in this order, so they are accepted in this order: the silent
    // one is ahead of the one with something to say.
    let silent = try Caller(connectingTo: address)
    let speaking = try Caller(connectingTo: address)
    try await speaking.say(StatedHello.line(StatedHello.says(session: "s_speaking")))

    var arrived: [any SessionConnection] = []
    for await connection in arriving {
      arrived.append(connection)
      if arrived.count == 2 {
        break
      }
    }

    #expect(arrived.count == 2, "accepting is never held up by a connection that says nothing")
    #expect(try await arrived[1].hello().origin.session == "s_speaking")
    silent.hangUp()
    await acceptor.release()
  }

  // @use-case:end wire.connections.many-connections-are-served-at-once#unit-tests.a-connection-that-never-says-who-it-is-holds-up-nobody

  // @use-case:wire.connections.many-connections-are-served-at-once#unit-tests.each-connection-s-messages-stay-on-that-connection
  @Test func `each connection's messages stay on that connection`() async throws {
    let one = SocketPair()
    let other = SocketPair()
    let first = SocketSession(over: DescriptorChannel(descriptor: one.mine), clock: ManualClock())
    let second = SocketSession(
      over: DescriptorChannel(descriptor: other.mine),
      clock: ManualClock(),
    )

    try await one.theySay(StatedHello.line(StatedHello.says(session: "s_one")))
    try await other.theySay(StatedHello.line(StatedHello.says(session: "s_other")))

    #expect(try await first.hello().origin.session == "s_one")
    #expect(try await second.hello().origin.session == "s_other")
    await first.close()
    await second.close()
  }
  // @use-case:end wire.connections.many-connections-are-served-at-once#unit-tests.each-connection-s-messages-stay-on-that-connection
}
