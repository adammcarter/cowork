//: @use-case:config.document.any_bytes_are_a_document_or_a_refusal
import Foundation
import Testing
import TestSupport
@testable import CoworkConfig

/// Whatever bytes arrive, the reader answers with a document or `Malformed`.
/// Never a crash, never a hang. The corruptions start from the real files in the
/// corpus; the heavier run lives in CoworkStress.
@Suite("config.document.any_bytes_are_a_document_or_a_refusal")
struct AnyBytesAreADocumentOrARefusalTests {
  let reader: any DocumentReading = TOMLDocumentReader()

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

  @Test(arguments: Seeds.fuzz)
  func `random bytes are a document or a refusal`(seed: UInt64) {
    var random = SeededGenerator(seed: seed)
    let count = Int.random(in: 0 ... 200, using: &random)
    let bytes = (0 ..< count).map { _ in UInt8.random(in: 0 ... 255, using: &random) }
    _ = try? reader.read(String(decoding: bytes, as: UTF8.self))
  }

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

  @Test(.soak, arguments: Seeds.soak)
  func `twenty thousand random inputs are each a document or a refusal`(seed: UInt64) {
    var random = SeededGenerator(seed: seed)
    let count = Int.random(in: 0 ... 400, using: &random)
    let bytes = (0 ..< count).map { _ in UInt8.random(in: 0 ... 255, using: &random) }
    _ = try? reader.read(String(decoding: bytes, as: UTF8.self))
  }
}

//: @use-case:end config.document.any_bytes_are_a_document_or_a_refusal
