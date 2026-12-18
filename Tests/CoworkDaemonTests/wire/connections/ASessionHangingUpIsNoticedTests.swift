import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A hang-up that nobody notices is a connection the daemon waits on forever
/// and a descriptor it never gets back. Noticing it is not the same as ending
/// the session's work: the work outliving the pipe is what the daemon is for.
@Suite("wire.connections.a-session-hanging-up-is-noticed", .timeLimit(.minutes(1)))
struct ASessionHangingUpIsNoticedTests {
  // @use-case:wire.connections.a-session-hanging-up-is-noticed#unit-tests.the-stream-of-asks-finishes-when-the-far-end-goes
  @Test func `the stream of asks finishes when the far end goes`() async throws {
    let pair = SocketPair()
    let session = SocketSession(
      over: DescriptorChannel(descriptor: pair.mine, owning: true),
      clock: ManualClock(),
    )
    try await pair.theySay(StatedHello.line(StatedHello.says()))
    _ = try await session.hello()

    pair.theyHangUp()

    var asked = 0
    for await _ in await session.asks() {
      asked += 1
    }
    #expect(asked == 0, "the stream finished rather than waiting forever")
  }

  // @use-case:end wire.connections.a-session-hanging-up-is-noticed#unit-tests.the-stream-of-asks-finishes-when-the-far-end-goes

  // @use-case:wire.connections.a-session-hanging-up-is-noticed#unit-tests.a-partial-message-left-unfinished-at-the-hang-up-is-never-delivered
  @Test func `a partial message left unfinished at the hang-up is never delivered`()
    async
  {
    let channel = MemoryChannel()
    let session = SocketSession(
      over: channel,
      clock: ManualClock(),
      failures: MemoryFailureReporter(),
    )
    channel.arrive(Array("{\"cancel\":".utf8))

    channel.hangUp()

    var delivered = 0
    for await _ in await session.asks() {
      delivered += 1
    }
    #expect(delivered == 0)
    #expect(await session.refusalCount == 0, "an unfinished line is not a refused one")
  }

  // @use-case:end wire.connections.a-session-hanging-up-is-noticed#unit-tests.a-partial-message-left-unfinished-at-the-hang-up-is-never-delivered

  // @use-case:wire.connections.a-session-hanging-up-is-noticed#unit-tests.a-hang-up-with-nothing-sent-at-all-finishes-the-hello
  @Test func `a hang-up with nothing sent at all finishes the hello`() async {
    let channel = MemoryChannel()
    let session = SocketSession(
      over: channel,
      clock: ManualClock(),
      failures: MemoryFailureReporter(),
    )

    channel.hangUp()

    await #expect(throws: AttachRefusal.hungUpBeforeSayingWhoItWas) {
      try await session.hello()
    }
  }

  // @use-case:end wire.connections.a-session-hanging-up-is-noticed#unit-tests.a-hang-up-with-nothing-sent-at-all-finishes-the-hello

  // @use-case:wire.connections.a-session-hanging-up-is-noticed#unit-tests.letting-go-twice-changes-nothing
  @Test func `letting go twice changes nothing`() async {
    let channel = MemoryChannel()
    let session = SocketSession(
      over: channel,
      clock: ManualClock(),
      failures: MemoryFailureReporter(),
    )

    await session.close()
    await session.close()

    #expect(channel.releases == 1)
  }

  // @use-case:end wire.connections.a-session-hanging-up-is-noticed#unit-tests.letting-go-twice-changes-nothing

  // @use-case:wire.connections.a-session-hanging-up-is-noticed#unit-tests.a-hang-up-while-a-write-is-in-flight-ends-that-write-by-name
  @Test func `a hang-up while a write is in flight ends that write by name`() async throws {
    let pair = SocketPair()
    let channel = DescriptorChannel(descriptor: pair.mine, owning: true)
    pair.disown(pair.mine)
    pair.theyHangUp()

    // A far end that has gone is an error to this sender, and never a signal.
    var fault: WireFault?
    do {
      try await ConnectionWire(over: channel).send(Array(repeating: 65, count: 1 << 20))
    } catch {
      fault = error
    }
    #expect(fault != nil, "the sender is told, and the process lives")
  }
  // @use-case:end wire.connections.a-session-hanging-up-is-noticed#unit-tests.a-hang-up-while-a-write-is-in-flight-ends-that-write-by-name
}
