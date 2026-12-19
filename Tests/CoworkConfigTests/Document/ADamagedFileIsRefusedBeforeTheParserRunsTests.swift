import Testing
import TestSupport
@testable import CoworkConfig

/// A file carrying U+FFFD was not valid UTF-8 when it was written. It is
/// refused by name here rather than handed to the parser, which reaches an
/// internal decoder assertion on it: a trap where assertions are compiled in,
/// and an optimiser assumption on a false premise where they are not.
@Suite("config.document.a_damaged_file_is_refused_before_the_parser_runs")
struct ADamagedFileIsRefusedBeforeTheParserRunsTests {
  let reader: any DocumentReading = TOMLDocumentReader()

  /// The exact input the fuzz suite found: one corrupted byte in the smallest
  /// valid file, decoded to a replacement character.
  @Test func `the input that took the parser down is a refusal`() {
    #expect(throws: Malformed.self) {
      try reader.read("# smallest file\nschema\u{FFFD}= 1\n")
    }
  }

  @Test(arguments: [
    "schema\u{FFFD}= 1",
    "\u{FFFD}",
    "schema = 1\nx = \"\u{FFFD}\"",
    "schema = 1\n# \u{FFFD}\n",
  ])
  func `a replacement character anywhere is refused, never parsed`(text: String) {
    #expect(throws: Malformed.self) {
      try reader.read(text)
    }
  }

  @Test func `the refusal names the line and says what it means`() throws {
    do {
      _ = try reader.read("schema = 1\n\nx = \"\u{FFFD}\"\n")
      Issue.record("a damaged file must be refused")
    } catch {
      guard case let .notTOML(reason) = error else { return }
      #expect(reason.contains("line 3"))
      #expect(reason.contains("valid UTF-8"))
    }
  }

  @Test func `a file with no replacement character still reads`() throws {
    let document = try reader.read("schema = 1\n")
    #expect(document["schema"] != nil)
  }
}
