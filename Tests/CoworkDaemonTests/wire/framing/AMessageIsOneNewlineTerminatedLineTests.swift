import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// The wire carries newline-delimited JSON and nothing else, so where one
/// message stops and the next starts is the whole of the protocol's shape.
@Suite("wire.framing.a-message-is-one-newline-terminated-line")
struct AMessageIsOneNewlineTerminatedLineTests {
  // @use-case:wire.framing.a-message-is-one-newline-terminated-line#unit-tests.a-message-written-to-the-wire-is-one-line-with-one-newline
  @Test func `a message written to the wire is one line with one newline`() async throws {
    let channel = MemoryChannel()
    let said = try WireCoder().encode(["said": "a value\nwith a newline in it"])

    try await ConnectionWire(over: channel, through: WriteTurns()).send(said)

    #expect(channel.pushed.last == UInt8(ascii: "\n"))
    #expect(
      channel.pushed.dropLast().count(of: UInt8(ascii: "\n")) == 0,
      "the message itself carries none, however the value is spelled",
    )
    #expect(channel.lines.count == 1, "and it frames back up as exactly one message")
  }

  // @use-case:end wire.framing.a-message-is-one-newline-terminated-line#unit-tests.a-message-written-to-the-wire-is-one-line-with-one-newline

  // @use-case:wire.framing.a-message-is-one-newline-terminated-line#unit-tests.a-complete-line-is-delivered-without-its-newline
  @Test func `a complete line is delivered without its newline`() {
    var frames = LineFrames()

    #expect(frames.take(Array("one message\n".utf8)) == [.message("one message")])
  }

  // @use-case:end wire.framing.a-message-is-one-newline-terminated-line#unit-tests.a-complete-line-is-delivered-without-its-newline

  // @use-case:wire.framing.a-message-is-one-newline-terminated-line#unit-tests.where-a-line-stops
  @Test(arguments: [
    ("bytes after the last newline are held", "done\nnot yet", ["done"], 7),
    ("nothing but a partial line is held whole", "not yet", [], 7),
    ("a carriage return belongs to the line", "one\r\n", ["one\r"], 0),
    ("only whitespace is still a message", " \n", [" "], 0),
  ]) func `where a line stops`(
    _ what: String, arriving: String, delivered: [String], held: Int,
  ) {
    var frames = LineFrames()

    let framed = frames.take(Array(arriving.utf8))

    #expect(framed == delivered.map { .message($0) }, "\(what)")
    #expect(frames.held == held, "\(what): what is not a message yet is held")
  }

  // @use-case:end wire.framing.a-message-is-one-newline-terminated-line#unit-tests.where-a-line-stops

  // @use-case:wire.framing.a-message-is-one-newline-terminated-line#unit-tests.an-empty-line-is-not-a-message-and-is-passed-to-nobody
  @Test func `an empty line is not a message and is passed to nobody`() {
    var frames = LineFrames()

    #expect(frames.take(Array("\n\n\nsomething\n\n".utf8)) == [.message("something")])
    #expect(frames.held == 0)
  }
  // @use-case:end wire.framing.a-message-is-one-newline-terminated-line#unit-tests.an-empty-line-is-not-a-message-and-is-passed-to-nobody
}

// MARK: - Helpers

private extension [UInt8] {
  func count(of byte: UInt8) -> Int {
    filter { $0 == byte }.count
  }
}
