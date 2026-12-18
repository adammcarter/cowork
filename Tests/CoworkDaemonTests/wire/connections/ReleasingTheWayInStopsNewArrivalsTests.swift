import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Letting go of the way in is SEPARATE from leaving, and it has to be: before
/// it was, a retiring daemon held the way in for as long as its longest worker
/// and refused every session on the machine meanwhile. The successor takes the
/// address now; this one drains off to one side with its sessions undisturbed.
@Suite("wire.connections.releasing-the-way-in-stops-new-arrivals", .timeLimit(.minutes(1)))
struct ReleasingTheWayInStopsNewArrivalsTests {
  // @use-case:wire.connections.releasing-the-way-in-stops-new-arrivals#unit-tests.new-connections-no-longer-arrive-and-the-stream-finishes
  @Test func `new connections no longer arrive and the stream finishes`() async throws {
    let root = try TemporaryRoot()
    let address = try SocketAddress(forConfigurationAt: root.configuration)
    let acceptor = SocketAcceptor(at: address, over: UnixListener())
    let arriving = await acceptor.arrivals()
    let attached = try Caller(connectingTo: address)

    await acceptor.release()

    var arrived = 0
    for await _ in arriving {
      arrived += 1
    }
    #expect(arrived <= 1, "the stream finished rather than going on")
    #expect((try? Caller(connectingTo: address)) == nil, "and nothing new can connect")
    attached.hangUp()
  }

  // @use-case:end wire.connections.releasing-the-way-in-stops-new-arrivals#unit-tests.new-connections-no-longer-arrive-and-the-stream-finishes

  // @use-case:wire.connections.releasing-the-way-in-stops-new-arrivals#unit-tests.a-session-already-attached-goes-on-as-if-nothing-happened
  @Test func `a session already attached goes on as if nothing happened`() async throws {
    let root = try TemporaryRoot()
    let address = try SocketAddress(forConfigurationAt: root.configuration)
    let acceptor = SocketAcceptor(at: address, over: UnixListener())
    let arriving = await acceptor.arrivals()
    let attached = try Caller(connectingTo: address)
    try await attached.say(StatedHello.line(StatedHello.says(session: "s_attached")))

    var connection: (any SessionConnection)?
    for await arrival in arriving {
      connection = arrival
      break
    }
    let session = try #require(connection)
    await acceptor.release()

    #expect(try await session.hello().origin.session == "s_attached")
    await session.say(.serving(notes: ["still here"], resuming: []))
    #expect(await attached.nextLine()?.contains("still here") == true)
  }

  // @use-case:end wire.connections.releasing-the-way-in-stops-new-arrivals#unit-tests.a-session-already-attached-goes-on-as-if-nothing-happened

  // @use-case:wire.connections.releasing-the-way-in-stops-new-arrivals#unit-tests.the-address-is-free-for-a-successor-to-take
  @Test func `the address is free for a successor to take`() async throws {
    let root = try TemporaryRoot()
    let address = try SocketAddress(forConfigurationAt: root.configuration)
    let first = SocketAcceptor(at: address, over: UnixListener())
    _ = await first.arrivals()

    await first.release()

    let successor = SocketAcceptor(at: address, over: UnixListener())
    _ = await successor.arrivals()
    #expect(await successor.refusal == nil, "the successor takes it now")
    #expect((try? Caller(connectingTo: address)) != nil)
    await successor.release()
  }

  // @use-case:end wire.connections.releasing-the-way-in-stops-new-arrivals#unit-tests.the-address-is-free-for-a-successor-to-take

  // @use-case:wire.connections.releasing-the-way-in-stops-new-arrivals#unit-tests.letting-go-twice-changes-nothing-and-letting-go-first-does-too
  @Test func `letting go twice changes nothing, and letting go first does too`() async throws {
    let root = try TemporaryRoot()
    let address = try SocketAddress(forConfigurationAt: root.configuration)
    let acceptor = SocketAcceptor(at: address, over: UnixListener())

    await acceptor.release()
    await acceptor.release()

    var arrived = 0
    for await _ in await acceptor.arrivals() {
      arrived += 1
    }
    #expect(arrived == 0, "released before anything ever connected")
  }
  // @use-case:end wire.connections.releasing-the-way-in-stops-new-arrivals#unit-tests.letting-go-twice-changes-nothing-and-letting-go-first-does-too
}
