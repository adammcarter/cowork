//: @use-case:wire.writes.a_blocked_session_write_has_a_deadline
import Darwin
import Testing
import TestSupport
@testable import CoworkWire

@Suite("wire.writes.a_blocked_session_write_has_a_deadline")
struct ABlockedSessionWriteHasADeadlineTests {
  @Test func `a completed write cancels its deadline and preserves the whole frame`() async throws {
    let channel = MemoryChannel(room: .atMost(3))
    let clock = ManualClock()
    let session = SocketSession(over: channel, clock: clock)
    try channel.arrive(StatedHello.line(StatedHello.says()))
    _ = try await session.hello()
    await session.say(.refused(message: "complete", status: 78))
    clock.advance(by: .seconds(11))
    #expect(channel.releases == 0)
    #expect(channel.lines.count == 1)
    #expect(channel.lines.first?.contains("complete") == true)
    await session.close()
  }

  @Test(arguments: ["deadline", "eof"])
  func `a stalled write closes and drops pending frames`(cause: String) async throws {
    let channel = MemoryChannel(room: .none)
    let clock = ManualClock()
    let session = SocketSession(over: channel, clock: clock)
    try channel.arrive(StatedHello.line(StatedHello.says()))
    _ = try await session.hello()
    channel.arrive(Array("queued\n".utf8))
    #expect(await eventually { await session.pendingFrameCount == 1 })
    let done = Observed<Bool>()
    let write = Task { await session.say(.refused(message: "refused", status: 78))
      await done.put(true)
    }
    #expect(await eventually { channel.waitedForRoom > 0 })
    if cause == "deadline" {
      clock.advance(by: .seconds(10))
    } else {
      channel.hangUp()
    }
    #expect(await eventually(within: .milliseconds(250)) { channel.releases == 1 })
    #expect(await session.pendingFrameCount == 0)
    #expect(await eventually(within: .milliseconds(250)) { await done.value == true })
    await session.close()
    await write.value
  }

  @Test func `a real half close aborts an unread socket write`() async throws {
    let pair = SocketPair()
    pair.disown(pair.mine)
    let session = SocketSession(
      over: DescriptorChannel(descriptor: pair.mine, owning: true),
      clock: ManualClock(),
    )
    try await pair.theySay(StatedHello.line(StatedHello.says()))
    _ = try await session.hello()
    let done = Observed<Bool>()
    let write = Task { await session.say(.refused(
      message: String(repeating: "x", count: 1 << 20),
      status: 78,
    ))
    await done.put(true)
    }
    #expect(await eventually { Self.hasBytes(pair.theirs) })
    #expect(shutdown(pair.theirs, SHUT_WR) == 0)
    #expect(await eventually(within: .milliseconds(300)) { await done.value == true })
    await session.close()
    pair.theyHangUp()
    await write.value
  }
}

private extension ABlockedSessionWriteHasADeadlineTests {
  static func hasBytes(_ descriptor: Int32) -> Bool {
    var byte: UInt8 = 0
    return recv(descriptor, &byte, 1, MSG_PEEK) == 1
  }
}

//: @use-case:end wire.writes.a_blocked_session_write_has_a_deadline
