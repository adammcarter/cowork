import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// THE SPLICE. Measured 2026-09-02 on the build this replaces: a notification
/// sent while a 512 KiB reply was half written went out INTO THE MIDDLE OF IT,
/// and the client saw a parse error at column 65538, one pipe buffer in.
///
/// The last test here is the one that gives the others their meaning: it drives
/// the same two messages through a wire with no serialisation and watches them
/// splice. A test that has never seen the failure it forbids is a test nobody
/// knows the sensitivity of.
@Suite("wire.writes.a-message-sent-mid-reply-lands-after-it", .timeLimit(.minutes(1)))
struct AMessageSentMidReplyLandsAfterItTests {
  // @use-case:wire.writes.a-message-sent-mid-reply-lands-after-it#unit-tests.a-notification-sent-mid-reply-lands-after-it-never-inside-it
  @Test func `a notification sent mid-reply lands after it, never inside it`() async throws {
    let channel = MemoryChannel(room: .atMost(4096))
    let wire = ConnectionWire(over: channel)
    let reply = Array(String(repeating: "R", count: 512 * 1024).utf8)

    // HELD MID-MESSAGE, so the reply is genuinely in flight when the
    // notification is sent. Left to itself the reply simply finishes first, and
    // then this proves nothing.
    channel.hold(after: 4096)
    async let replied: Void = wire.send(reply)
    #expect(await eventually { channel.pushed.count == 4096 }, "the reply is half written")
    async let notified: Void = wire.send(Array("NOTIFICATION".utf8))
    #expect(await channel.until { $0.waitingForRoom == 1 }, "the reply holds the wire")
    channel.letThrough()
    _ = try await (replied, notified)

    #expect(channel.lines == [String(decoding: reply, as: UTF8.self), "NOTIFICATION"])
  }

  // @use-case:end wire.writes.a-message-sent-mid-reply-lands-after-it#unit-tests.a-notification-sent-mid-reply-lands-after-it-never-inside-it

  // @use-case:wire.writes.a-message-sent-mid-reply-lands-after-it#unit-tests.every-message-on-the-wire-is-a-whole-line
  @Test func `every message on the wire is a whole line`() async {
    let channel = MemoryChannel(room: .atMost(512))
    let wire = ConnectionWire(over: channel)
    let sent = (1 ... 10).map { Array(String(repeating: "\($0 % 10)", count: $0 * 5000).utf8) }

    await withTaskGroup(of: Void.self) { senders in
      for message in sent {
        senders.addTask { try? await wire.send(message) }
      }
    }

    let arrived = channel.lines
    #expect(arrived.count == 10, "ten senders, ten whole messages")
    #expect(Set(arrived) == Set(sent.map { String(decoding: $0, as: UTF8.self) }))
  }

  // @use-case:end wire.writes.a-message-sent-mid-reply-lands-after-it#unit-tests.every-message-on-the-wire-is-a-whole-line

  // @use-case:wire.writes.a-message-sent-mid-reply-lands-after-it#unit-tests.a-sender-arriving-while-the-wire-waits-for-room-still-lands-whole
  @Test func `a sender arriving while the wire waits for room still lands whole`() async throws {
    let channel = MemoryChannel(room: .none)
    let wire = ConnectionWire(over: channel)

    async let first: Void = wire.send(Array("first".utf8))
    #expect(await eventually { channel.waitedForRoom > 0 }, "the first write is waiting")
    async let second: Void = wire.send(Array("second".utf8))
    channel.makeRoom()
    _ = try await (first, second)

    #expect(channel.lines == ["first", "second"])
  }

  // @use-case:end wire.writes.a-message-sent-mid-reply-lands-after-it#unit-tests.a-sender-arriving-while-the-wire-waits-for-room-still-lands-whole

  // @use-case:wire.writes.a-message-sent-mid-reply-lands-after-it#unit-tests.the-same-two-messages-through-an-unserialised-writer-do-splice
  @Test func `the same two messages through an unserialised writer DO splice`() async {
    var spliced = 0
    for _ in 1 ... 20 where await splicedOnce() {
      spliced += 1
    }

    #expect(spliced > 0, "the defect this row exists for must be reachable without the queue")
  }
  // @use-case:end wire.writes.a-message-sent-mid-reply-lands-after-it#unit-tests.the-same-two-messages-through-an-unserialised-writer-do-splice
}

// MARK: - Helpers

private extension AMessageSentMidReplyLandsAfterItTests {
  /// One round against the wire WITHOUT its serialisation. Answers whether the
  /// short message landed inside the long one rather than after it.
  func splicedOnce() async -> Bool {
    let channel = MemoryChannel(room: .atMost(4096))
    let naive = NaiveWire(over: channel)
    let reply = Array(String(repeating: "R", count: 512 * 1024).utf8)

    channel.hold(after: 4096)
    async let replied: Void = naive.send(reply)
    _ = await eventually { channel.pushed.count == 4096 }
    async let notified: Void = naive.send(Array("NOTIFICATION".utf8))
    // Unserialised, both writers spin on the held channel; enough pushes have
    // gone by that the notification has had its turns at it.
    _ = await channel.until { $0.pushAttempts > 8 }
    channel.letThrough()
    _ = try? await (replied, notified)

    return channel.lines != [String(decoding: reply, as: UTF8.self), "NOTIFICATION"]
  }
}
