import Foundation
import Testing
import TestSupport
@testable import CoworkConfig

/// Whatever bytes arrive, the reader answers with a document or `Malformed`.
/// Never a crash, never a hang. The corruptions start from the real files in the
/// corpus; the heavier run lives in CoworkStress.
@Suite("config.document.any-bytes-are-a-document-or-a-refusal")
struct AnyBytesAreADocumentOrARefusalTests {
  let reader: any DocumentReading = TOMLDocumentReader()

  // @use-case:config.document.any-bytes-are-a-document-or-a-refusal#unit-tests.one-corrupted-byte-in-a-valid-file-is-a-document-or-a-refusal
  @Test(arguments: Fixtures.valid, Seeds.fuzzPerFile)
  func `one corrupted byte in a valid file is a document or a refusal`(
    file: Fixtures.File, seed: UInt64,
  ) throws {
    var random = SeededGenerator(seed: seed)
    var bytes = try Array(file.text.utf8)
    let index = Int.random(in: 0 ..< bytes.count, using: &random)
    bytes[index] = UInt8.random(in: 0 ... 255, using: &random)
    _ = try? reader.read(String(decoding: bytes, as: UTF8.self))
  }

  // @use-case:end config.document.any-bytes-are-a-document-or-a-refusal#unit-tests.one-corrupted-byte-in-a-valid-file-is-a-document-or-a-refusal

  // @use-case:config.document.any-bytes-are-a-document-or-a-refusal#unit-tests.a-truncated-valid-file-is-a-document-or-a-refusal
  @Test(arguments: Fixtures.valid, Seeds.truncationsPerFile)
  func `a truncated valid file is a document or a refusal`(
    file: Fixtures.File,
    seed: UInt64,
  ) throws {
    var random = SeededGenerator(seed: seed)
    let text = try file.text
    let cut = Int.random(in: 0 ..< text.utf8.count, using: &random)
    _ = try? reader.read(String(decoding: Array(text.utf8.prefix(cut)), as: UTF8.self))
  }

  // @use-case:end config.document.any-bytes-are-a-document-or-a-refusal#unit-tests.a-truncated-valid-file-is-a-document-or-a-refusal

  // @use-case:config.document.any-bytes-are-a-document-or-a-refusal#unit-tests.random-bytes-are-a-document-or-a-refusal
  @Test(arguments: Seeds.fuzz)
  func `random bytes are a document or a refusal`(seed: UInt64) {
    var random = SeededGenerator(seed: seed)
    let count = Int.random(in: 0 ... 200, using: &random)
    let bytes = (0 ..< count).map { _ in UInt8.random(in: 0 ... 255, using: &random) }
    _ = try? reader.read(String(decoding: bytes, as: UTF8.self))
  }

  // @use-case:end config.document.any-bytes-are-a-document-or-a-refusal#unit-tests.random-bytes-are-a-document-or-a-refusal

  // @use-case:config.document.any-bytes-are-a-document-or-a-refusal#unit-tests.random-valid-text-reaches-the-parser-and-is-a-document-or-a-refusal
  /// Random bytes are almost never valid UTF-8, so decoding them leaves U+FFFD
  /// and `ReplacementGuard` refuses them before the parser is reached: measured
  /// at 297 of 300 seeds. That makes the case above a test of the guard. This
  /// one draws from scalars that survive a UTF-8 round trip, so the parser is
  /// still the thing being fuzzed.
  @Test(arguments: Seeds.fuzz)
  func `random valid text reaches the parser and is a document or a refusal`(seed: UInt64) {
    var random = SeededGenerator(seed: seed)
    let count = Int.random(in: 0 ... 200, using: &random)
    let text = String((0 ..< count).map { _ in Self.scalar(using: &random) })

    #expect(!text.unicodeScalars.contains { $0.value == 0xFFFD }, "the guard would eat this")
    _ = try? reader.read(text)
  }

  // @use-case:end config.document.any-bytes-are-a-document-or-a-refusal#unit-tests.random-valid-text-reaches-the-parser-and-is-a-document-or-a-refusal

  // @use-case:config.document.any-bytes-are-a-document-or-a-refusal#unit-tests.a-hostile-string-as-a-value-round-trips-or-is-refused
  @Test(arguments: Hostile.strings)
  func `a hostile string as a value round-trips or is refused`(text: String) {
    let escaped = text.unicodeScalars.map { scalar -> String in
      switch scalar {
      case "\"": "\\\""
      case "\\": "\\\\"
      case "\n": "\\n"
      case "\r": "\\r"
      case "\t": "\\t"
      case ..." ", "\u{7F}": String(format: "\\u%04X", scalar.value)
      default: String(scalar)
      }
    }.joined()
    if let document = try? reader.read("x = \"\(escaped)\"") {
      #expect(document["x"] == .string(text), "\(text.debugDescription)")
    }
  }

  // @use-case:end config.document.any-bytes-are-a-document-or-a-refusal#unit-tests.a-hostile-string-as-a-value-round-trips-or-is-refused

  // @use-case:config.document.any-bytes-are-a-document-or-a-refusal#unit-tests.twenty-thousand-random-inputs-are-each-a-document-or-a-refusal
  @Test(.soak, arguments: Seeds.soak)
  func `twenty thousand random inputs are each a document or a refusal`(seed: UInt64) {
    var random = SeededGenerator(seed: seed)
    let count = Int.random(in: 0 ... 400, using: &random)
    let bytes = (0 ..< count).map { _ in UInt8.random(in: 0 ... 255, using: &random) }
    _ = try? reader.read(String(decoding: bytes, as: UTF8.self))
  }
  // @use-case:end config.document.any-bytes-are-a-document-or-a-refusal#unit-tests.twenty-thousand-random-inputs-are-each-a-document-or-a-refusal
}

private extension AnyBytesAreADocumentOrARefusalTests {
  /// One scalar that survives a UTF-8 round trip: any scalar at all except the
  /// surrogate range, which has no encoding. Weighted toward the bytes a TOML
  /// parser actually branches on, so the fuzz spends most of its draws on
  /// structure rather than on arbitrary letters.
  static func scalar(using random: inout SeededGenerator) -> Character {
    let structural = Array(#"[]{}="'#.,\\ \t\n"#.unicodeScalars)
    if Int.random(in: 0 ..< 3, using: &random) > 0 {
      return Character(structural[Int.random(in: 0 ..< structural.count, using: &random)])
    }
    while true {
      let value = UInt32.random(in: 0 ... 0x10FFFF, using: &random)
      guard !(0xD800 ... 0xDFFF).contains(value), let scalar = UnicodeScalar(value) else {
        continue
      }
      return Character(scalar)
    }
  }
}
