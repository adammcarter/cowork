import Darwin
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("wire.writes.a-blocked-session-write-has-a-deadline")
struct ABlockedSessionWriteHasADeadlineTests {
  // @use-case:wire.writes.a-blocked-session-write-has-a-deadline#unit-tests.a-completed-write-cancels-its-deadline-and-preserves-the-whole-frame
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

  // @use-case:end wire.writes.a-blocked-session-write-has-a-deadline#unit-tests.a-completed-write-cancels-its-deadline-and-preserves-the-whole-frame

  // @use-case:wire.writes.a-blocked-session-write-has-a-deadline#unit-tests.a-stalled-write-releases-while-eof-preserves-pending-frames
  @Test(arguments: [
    "deadline",
    "eof",
  ])
  func `a stalled write releases while EOF preserves pending frames`(cause: String) async throws {
    let channel = MemoryChannel(room: .none)
    let clock = ManualClock()
    let session = SocketSession(over: channel, clock: clock)
    try channel.arrive(StatedHello.line(StatedHello.says()))
    _ = try await session.hello()
    try channel.arrive(WireCoder().encode(SessionAsk.cancel(DaemonStage.id(1)))
      + [UInt8(ascii: "\n")])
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
    await write.value
    #expect(channel.releases == 1)
    // An outbound greeting after EOF must not discard already accepted input.
    await session.say(.serving(notes: [], resuming: []))
    #expect(await session.pendingFrameCount == (cause == "eof" ? 1 : 0))
    var delivered = 0
    for await ask in await session.asks() {
      guard case let .cancel(id) = ask else {
        Issue.record("Unexpected queued ask")
        continue
      }
      #expect(id == DaemonStage.id(1))
      delivered += 1
    }
    #expect(delivered == (cause == "eof" ? 1 : 0))
    #expect(await session.pendingFrameCount == 0)
    #expect(await done.value == true)
    await session.close()
  }

  // @use-case:end wire.writes.a-blocked-session-write-has-a-deadline#unit-tests.a-stalled-write-releases-while-eof-preserves-pending-frames

  // @use-case:wire.writes.a-blocked-session-write-has-a-deadline#unit-tests.a-real-half-close-aborts-an-unread-socket-write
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
    await write.value
    #expect(await done.value == true)
    await session.close()
    pair.theyHangUp()
  }
  // @use-case:end wire.writes.a-blocked-session-write-has-a-deadline#unit-tests.a-real-half-close-aborts-an-unread-socket-write
}

private extension ABlockedSessionWriteHasADeadlineTests {
  static func hasBytes(_ descriptor: Int32) -> Bool {
    var byte: UInt8 = 0
    return recv(descriptor, &byte, 1, MSG_PEEK) == 1
  }
}
