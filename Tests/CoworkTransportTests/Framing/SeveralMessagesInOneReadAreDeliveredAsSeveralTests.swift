//: @use-case:wire.framing.several_messages_in_one_read_are_delivered_as_several
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// The other half of the same rule: forty messages can arrive in one read, and
/// a reader that takes the first and drops the rest loses asks silently.
@Suite("wire.framing.several_messages_in_one_read_are_delivered_as_several")
struct SeveralMessagesInOneReadAreDeliveredAsSeveralTests {
  @Test func `three messages in one arrival are three messages, in order`() {
    var frames = LineFrames()

    let framed = frames.take(Array("one\ntwo\nthree\n".utf8))

    #expect(framed == [.message("one"), .message("two"), .message("three")])
    #expect(frames.held == 0)
  }

  @Test func `a trailing partial message is held for the next arrival`() {
    var frames = LineFrames()

    #expect(frames.take(Array("one\ntwo\nthr".utf8)) == [.message("one"), .message("two")])
    #expect(frames.take(Array("ee\n".utf8)) == [.message("three")])
  }

  @Test func `empty lines between messages change nothing about the order of the rest`() {
    var frames = LineFrames()

    let framed = frames.take(Array("\none\n\n\ntwo\n\n".utf8))

    #expect(framed == [.message("one"), .message("two")])
  }

  @Test func `a thousand messages in one arrival are a thousand messages`() {
    var frames = LineFrames()
    let sent = (1 ... 1000).map { "message \($0)" }

    let framed = frames.take(Array(sent.map { $0 + "\n" }.joined().utf8))

    #expect(framed == sent.map { .message($0) })
  }
}

//: @use-case:end wire.framing.several_messages_in_one_read_are_delivered_as_several
