import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// The kernel takes what it has room for and says so. Treating that number as
/// "sent" is how half a message goes out and the sender is told it went.
@Suite("wire.writes.a-partly-accepted-write-is-finished", .timeLimit(.minutes(1)))
struct APartlyAcceptedWriteIsFinishedTests {
  // @use-case:wire.writes.a-partly-accepted-write-is-finished#unit-tests.a-channel-that-runs-out-of-room-mid-message-is-waited-for-and-finished
  @Test func `a channel that runs out of room mid-message is waited for and finished`()
    async throws
  {
    let channel = MemoryChannel(room: .atMost(8))
    let message = Array("a message longer than eight bytes".utf8)

    channel.makeRoom(.none)
    async let sent: Void = ConnectionWire(over: channel).send(message)
    #expect(await channel.until { $0.waitedForRoom > 0 }, "no room is a wait")
    channel.makeRoom(.atMost(8))
    try await sent

    #expect(channel.pushed == message + [UInt8(ascii: "\n")], "every byte, in order")
  }

  // @use-case:end wire.writes.a-partly-accepted-write-is-finished#unit-tests.a-channel-that-runs-out-of-room-mid-message-is-waited-for-and-finished

  // @use-case:wire.writes.a-partly-accepted-write-is-finished#unit-tests.however-grudging-the-channel-the-message-is-finished
  @Test(arguments: [
    ("no room on the very first push", MemoryChannel.Room.none, 1),
    ("a few bytes at a time", MemoryChannel.Room.atMost(3), 0),
    ("one byte at a time", MemoryChannel.Room.atMost(1), 0),
  ]) func `however grudging the channel, the message is finished`(
    _ what: String, room: MemoryChannel.Room, opening: Int,
  ) async throws {
    let channel = MemoryChannel(room: room)
    let message = Array("finished, not lost".utf8)

    if opening > 0 {
      async let sent: Void = ConnectionWire(over: channel).send(message)
      #expect(await channel.until { $0.waitedForRoom > 0 })
      channel.makeRoom(.atMost(4))
      try await sent
    } else {
      try await ConnectionWire(over: channel).send(message)
    }

    #expect(channel.lines == ["finished, not lost"], "\(what)")
  }

  // @use-case:end wire.writes.a-partly-accepted-write-is-finished#unit-tests.however-grudging-the-channel-the-message-is-finished

  // @use-case:wire.writes.a-partly-accepted-write-is-finished#unit-tests.no-room-is-never-an-error-and-never-a-truncated-message
  @Test func `no room is never an error and never a truncated message`() async throws {
    let channel = MemoryChannel(room: .none)

    async let sent: Void = ConnectionWire(over: channel).send(Array("waiting".utf8))
    #expect(await channel.until { $0.waitingForRoom > 0 }, "it waits rather than failing")
    #expect(channel.pushed.isEmpty, "and nothing partial has gone out")
    channel.makeRoom()
    try await sent

    #expect(channel.lines == ["waiting"])
  }

  // @use-case:end wire.writes.a-partly-accepted-write-is-finished#unit-tests.no-room-is-never-an-error-and-never-a-truncated-message

  // @use-case:wire.writes.a-partly-accepted-write-is-finished#unit-tests.an-interrupted-push-is-retried-rather-than-reported-as-a-failure
  @Test func `an interrupted push is retried rather than reported as a failure`() async throws {
    let channel = MemoryChannel(room: .atMost(4))
    let message = Array("interrupted".utf8)

    // A push that takes nothing without erroring is exactly what an interrupted
    // write looks like from here: no bytes, no fault, try again.
    channel.makeRoom(.atMost(0))
    async let sent: Void = ConnectionWire(over: channel).send(message)
    #expect(await channel.until { $0.waitedForRoom > 0 })
    channel.makeRoom(.atMost(4))
    try await sent

    #expect(channel.lines == ["interrupted"])
  }

  // @use-case:end wire.writes.a-partly-accepted-write-is-finished#unit-tests.an-interrupted-push-is-retried-rather-than-reported-as-a-failure

  // @use-case:wire.writes.a-partly-accepted-write-is-finished#unit-tests.a-real-socket-with-no-room-is-waited-for-never-reported-as-an-error
  /// **Against the KERNEL, not the fake.** Every case above proves the rule
  /// about a channel that says it took nothing; this one proves the real
  /// channel says that in the first place. Without it, a socket answering
  /// `EAGAIN` with a fault instead of a zero would fail no test here at all —
  /// measured on 2026-09-06, when exactly that mutation left this suite green.
  @Test func `a real socket with no room is waited for, never reported as an error`()
    async throws
  {
    let pair = SocketPair()
    let channel = MockCountedChannel(over: DescriptorChannel(descriptor: pair.mine))
    let wire = ConnectionWire(over: channel)
    // Far larger than any socket buffer, and nobody reads until the kernel has
    // said it has no room, so the sender is made to wait at least once.
    let message = String(repeating: "R", count: 512 * 1024)
    let listening = WholeLines(on: pair.theirs)

    async let arrived: [String] = {
      await channel.waited(1)
      return await listening.lines(1)
    }()
    try await wire.send(Array(message.utf8))
    let said = await arrived
    await channel.letGo()

    #expect(channel.waitedForRoom > 0, "the kernel said it had no room")
    #expect(said == [message], "every byte, after however many waits it took")
  }
  // @use-case:end wire.writes.a-partly-accepted-write-is-finished#unit-tests.a-real-socket-with-no-room-is-waited-for-never-reported-as-an-error
}
