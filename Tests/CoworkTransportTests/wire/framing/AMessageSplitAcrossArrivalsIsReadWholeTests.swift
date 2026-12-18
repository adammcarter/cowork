import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A socket read boundary has no relationship to a message boundary. One
/// message can arrive in forty pieces, and a reader that forgets that is a
/// reader that truncates somebody's ask at whatever byte the kernel felt like.
@Suite("wire.framing.a-message-split-across-arrivals-is-read-whole")
struct AMessageSplitAcrossArrivalsIsReadWholeTests {
  // @use-case:wire.framing.a-message-split-across-arrivals-is-read-whole#unit-tests.nothing-is-delivered-until-the-newline-arrives-and-then-the-whole-message-is
  @Test func `nothing is delivered until the newline arrives, and then the whole message is`() {
    var frames = LineFrames()
    let message = "a rather long ask that arrives in pieces"

    for byte in Array(message.utf8) {
      #expect(frames.take([byte]).isEmpty, "no message before the newline")
    }

    #expect(frames.take(Array("\n".utf8)) == [.message(message)])
    #expect(frames.held == 0)
  }

  // @use-case:end wire.framing.a-message-split-across-arrivals-is-read-whole#unit-tests.nothing-is-delivered-until-the-newline-arrives-and-then-the-whole-message-is

  // @use-case:wire.framing.a-message-split-across-arrivals-is-read-whole#unit-tests.a-split-anywhere-reassembles-byte-identical
  @Test(arguments: 1 ... 12) func `a split anywhere reassembles byte-identical`(at split: Int) {
    var frames = LineFrames()
    let message = "λ 日本語 🙂 and a tail"
    let bytes = Array("\(message)\n".utf8)
    let cut = min(split, bytes.count - 1)

    let first = frames.take(bytes[..<cut])
    let rest = frames.take(bytes[cut...])

    #expect(first + rest == [.message(message)], "a split inside a character costs nothing")
  }

  // @use-case:end wire.framing.a-message-split-across-arrivals-is-read-whole#unit-tests.a-split-anywhere-reassembles-byte-identical

  // @use-case:wire.framing.a-message-split-across-arrivals-is-read-whole#unit-tests.a-split-immediately-before-the-newline-still-delivers-one-message
  @Test func `a split immediately before the newline still delivers one message`() {
    var frames = LineFrames()

    #expect(frames.take(Array("whole".utf8)).isEmpty)
    #expect(frames.take(Array("\n".utf8)) == [.message("whole")])
  }

  // @use-case:end wire.framing.a-message-split-across-arrivals-is-read-whole#unit-tests.a-split-immediately-before-the-newline-still-delivers-one-message

  // @use-case:wire.framing.a-message-split-across-arrivals-is-read-whole#unit-tests.a-message-that-never-finishes-is-never-delivered
  @Test func `a message that never finishes is never delivered`() {
    var frames = LineFrames()

    #expect(frames.take(Array("half a mess".utf8)).isEmpty)
    #expect(frames.take(Array("age with no end".utf8)).isEmpty)
    #expect(frames.held == 26, "held, and never mistaken for a shorter message")
  }
  // @use-case:end wire.framing.a-message-split-across-arrivals-is-read-whole#unit-tests.a-message-that-never-finishes-is-never-delivered
}
