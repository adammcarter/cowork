//: @use-case:wire.framing.a_line_beyond_the_ceiling_is_refused
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A reader with no ceiling is a reader one connection can hand the whole of
/// the machine's memory to, one byte at a time, by never sending a newline.
@Suite("wire.framing.a_line_beyond_the_ceiling_is_refused")
struct ALineBeyondTheCeilingIsRefusedTests {
  @Test func `an oversized line cannot turn its chunked cancel suffix into a message`() throws {
    var frames = LineFrames()
    let chunk = [UInt8](repeating: UInt8(ascii: "x"), count: 64 * 1024)
    for _ in 0 ..< 64 {
      #expect(frames.take(chunk).isEmpty)
    }
    #expect(frames.take([UInt8(ascii: "x")]) == [
      .refused(.aLineTooLongToBeAMessage(bytes: 4_194_305)),
    ])
    let id = LaunchStage().id
    let cancel = try WireCoder().encode(SessionAsk.cancel(id))
    #expect(frames.take(cancel).isEmpty)
    #expect(frames.held == 0)
    #expect(frames.take("\nafter\n".utf8) == [.message("after")])
  }

  @Test func `a refused line remains discarded through arbitrarily many arrivals`() {
    var frames = LineFrames(ceiling: 2)
    #expect(frames.take("xxx".utf8).count == 1)
    for _ in 0 ..< 10 {
      #expect(frames.take("payload".utf8).isEmpty)
      #expect(frames.held == 0)
    }
    #expect(frames.take("\nok\n".utf8) == [.message("ok")])
  }

  @Test func `a line past the ceiling is refused by name and says how much was pending`() {
    var frames = LineFrames(ceiling: 64)

    let framed = frames.take(Array(String(repeating: "x", count: 65).utf8))

    #expect(framed == [.refused(.aLineTooLongToBeAMessage(bytes: 65))])
    #expect("\(FramingRefusal.aLineTooLongToBeAMessage(bytes: 65))".contains("65"))
  }

  @Test func `nothing is held after the refusal: the buffer is dropped rather than grown`() {
    var frames = LineFrames(ceiling: 64)

    _ = frames.take(Array(String(repeating: "x", count: 200).utf8))

    #expect(frames.held == 0, "dropped, not grown")
  }

  @Test(arguments: [
    ("one under the ceiling is still pending", 63, false),
    ("exactly at the ceiling is still pending", 64, false),
    ("one byte past the ceiling is refused", 65, true),
    ("far past the ceiling is refused", 6400, true),
  ]) func `where the ceiling falls`(_ what: String, length: Int, refused: Bool) {
    var frames = LineFrames(ceiling: 64)

    let framed = frames.take(Array(String(repeating: "x", count: length).utf8))

    #expect(framed.isEmpty != refused, "\(what)")
  }

  @Test func `a line exactly at the ceiling is a message`() {
    var frames = LineFrames(ceiling: 64)
    let atTheCeiling = String(repeating: "x", count: 64)

    #expect(frames.take(Array("\(atTheCeiling)\n".utf8)) == [.message(atTheCeiling)])
  }

  @Test func `a refused line does not cost the valid one that follows it`() {
    var frames = LineFrames(ceiling: 64)

    let framed = frames.take(Array("\(String(repeating: "x", count: 100))\nafter\n".utf8))

    #expect(framed.contains(.message("after")), "the connection carries on")
  }
}

//: @use-case:end wire.framing.a_line_beyond_the_ceiling_is_refused
