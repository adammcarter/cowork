import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Repairing invalid bytes into a replacement character is the dangerous
/// version of this: it turns a message nobody sent into a message the daemon
/// acts on, and it does it silently. A line that is not text is refused.
@Suite("wire.framing.bytes-that-are-not-text-are-refused-rather-than-mangled")
struct BytesThatAreNotTextAreRefusedRatherThanMangledTests {
  // @use-case:wire.framing.bytes-that-are-not-text-are-refused-rather-than-mangled#unit-tests.a-line-that-is-not-valid-text-is-refused-by-name
  @Test(arguments: BytesThatAreNotTextAreRefusedRatherThanMangledTests.notText)
  func `a line that is not valid text is refused by name`(_ what: String, bytes: [UInt8]) {
    var frames = LineFrames()

    let framed = frames.take(bytes + [UInt8(ascii: "\n")])

    #expect(
      framed == [.refused(.bytesThatAreNotText(bytes: bytes.count))],
      "\(what) must be refused",
    )
  }

  // @use-case:end wire.framing.bytes-that-are-not-text-are-refused-rather-than-mangled#unit-tests.a-line-that-is-not-valid-text-is-refused-by-name

  // @use-case:wire.framing.bytes-that-are-not-text-are-refused-rather-than-mangled#unit-tests.no-refused-line-is-ever-delivered-in-any-repaired-form
  @Test func `no refused line is ever delivered in any repaired form`() {
    var frames = LineFrames()

    let framed = frames.take([0xFF, 0xFE] + Array("\n".utf8))

    for frame in framed {
      guard case let .message(said) = frame else { continue }
      Issue.record("a repaired message escaped: \(said.debugDescription)")
    }
  }

  // @use-case:end wire.framing.bytes-that-are-not-text-are-refused-rather-than-mangled#unit-tests.no-refused-line-is-ever-delivered-in-any-repaired-form

  // @use-case:wire.framing.bytes-that-are-not-text-are-refused-rather-than-mangled#unit-tests.a-nul-inside-valid-text-is-text-and-survives-whole
  @Test func `a NUL inside valid text is text, and survives whole`() {
    var frames = LineFrames()
    let withANul = "before\u{0}after"

    #expect(frames.take(Array("\(withANul)\n".utf8)) == [.message(withANul)])
  }

  // @use-case:end wire.framing.bytes-that-are-not-text-are-refused-rather-than-mangled#unit-tests.a-nul-inside-valid-text-is-text-and-survives-whole

  // @use-case:wire.framing.bytes-that-are-not-text-are-refused-rather-than-mangled#unit-tests.the-connection-carries-on-the-next-valid-line-is-delivered
  @Test func `the connection carries on: the next valid line is delivered`() {
    var frames = LineFrames()

    let framed = frames.take([0xFF] + Array("\nafter\n".utf8))

    #expect(framed.last == .message("after"))
    #expect(frames.held == 0)
  }

  // @use-case:end wire.framing.bytes-that-are-not-text-are-refused-rather-than-mangled#unit-tests.the-connection-carries-on-the-next-valid-line-is-delivered

  // @use-case:wire.framing.bytes-that-are-not-text-are-refused-rather-than-mangled#unit-tests.every-hostile-string-that-is-text-survives-as-itself
  /// Filtered on BYTES rather than characters: `"\r\n"` is one Character in
  /// Swift and does not contain `"\n"`, but it is two bytes on a wire and the
  /// second one ends the message.
  @Test func `every hostile string that IS text survives as itself`() {
    for hostile in Hostile.strings where !hostile.utf8.contains(UInt8(ascii: "\n")) {
      var frames = LineFrames()
      #expect(frames.take(Array("\(hostile)\n".utf8)) == expected(for: hostile))
    }
  }
  // @use-case:end wire.framing.bytes-that-are-not-text-are-refused-rather-than-mangled#unit-tests.every-hostile-string-that-is-text-survives-as-itself
}

// MARK: - Helpers

private extension BytesThatAreNotTextAreRefusedRatherThanMangledTests {
  /// Every shape of byte sequence that no valid text ever produces.
  static var notText: [(String, [UInt8])] {
    [
      ("a lone continuation byte", [0x80]),
      ("a truncated two-byte sequence", [0xC3]),
      ("a truncated three-byte sequence", [0xE2, 0x82]),
      ("an overlong encoding of a full stop", [0xC0, 0xAE]),
      ("a surrogate half", [0xED, 0xA0, 0x80]),
      ("a byte no encoding uses", [0xFF, 0xFE]),
      ("valid text with one bad byte in it", Array("ok".utf8) + [0xC3] + Array("also ok".utf8)),
    ]
  }

  /// An empty line is not a message; everything else that is text arrives as
  /// itself.
  func expected(for hostile: String) -> [Framed] {
    hostile.isEmpty ? [] : [.message(hostile)]
  }
}
