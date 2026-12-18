import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A socket buffer is finite and a 512 KiB reply does not fit in one, so a
/// write that stops at the first short push is a write that sends half a
/// message and calls it sent.
@Suite("wire.writes.a-large-reply-is-written-whole")
struct ALargeReplyIsWrittenWholeTests {
  // @use-case:wire.writes.a-large-reply-is-written-whole#unit-tests.every-byte-reaches-the-channel-in-order-and-one-newline-after-them
  @Test func `every byte reaches the channel, in order, and one newline after them`()
    async throws
  {
    let channel = MemoryChannel(room: .atMost(4096))
    let reply = Array(String(repeating: "reply ", count: 100_000).utf8)

    try await ConnectionWire(over: channel).send(reply)

    #expect(channel.pushed == reply + [UInt8(ascii: "\n")])
  }

  // @use-case:end wire.writes.a-large-reply-is-written-whole#unit-tests.every-byte-reaches-the-channel-in-order-and-one-newline-after-them

  // @use-case:wire.writes.a-large-reply-is-written-whole#unit-tests.whatever-its-size-the-message-arrives-whole
  @Test(arguments: [
    ("nothing at all", 0),
    ("one byte", 1),
    ("exactly one push", 4096),
    ("one byte more than one push", 4097),
    ("far more than any buffer", 512 * 1024),
  ]) func `whatever its size, the message arrives whole`(_ what: String, bytes: Int) async throws {
    let channel = MemoryChannel(room: .atMost(4096))
    let message = Array(repeating: UInt8(ascii: "x"), count: bytes)

    try await ConnectionWire(over: channel).send(message)

    #expect(channel.pushed == message + [UInt8(ascii: "\n")], "\(what)")
  }

  // @use-case:end wire.writes.a-large-reply-is-written-whole#unit-tests.whatever-its-size-the-message-arrives-whole

  // @use-case:wire.writes.a-large-reply-is-written-whole#unit-tests.a-channel-that-takes-one-byte-at-a-time-still-gets-the-whole-message
  @Test func `a channel that takes one byte at a time still gets the whole message`()
    async throws
  {
    let channel = MemoryChannel(room: .atMost(1))
    let message = Array("one byte at a time".utf8)

    try await ConnectionWire(over: channel).send(message)

    #expect(channel.lines == ["one byte at a time"])
  }

  // @use-case:end wire.writes.a-large-reply-is-written-whole#unit-tests.a-channel-that-takes-one-byte-at-a-time-still-gets-the-whole-message

  // @use-case:wire.writes.a-large-reply-is-written-whole#unit-tests.the-send-returns-only-once-the-last-byte-has-been-taken
  @Test func `the send returns only once the last byte has been taken`() async throws {
    let channel = MemoryChannel(room: .atMost(64))
    let message = Array(repeating: UInt8(ascii: "y"), count: 10000)

    try await ConnectionWire(over: channel).send(message)

    #expect(channel.pushed.count == 10001, "nothing is still owed when send returns")
  }
  // @use-case:end wire.writes.a-large-reply-is-written-whole#unit-tests.the-send-returns-only-once-the-last-byte-has-been-taken
}
