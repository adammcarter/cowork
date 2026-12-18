import Foundation
import Testing
import TestSupport
@testable import CoworkConfig

/// The guard in front of the parser. It exists because a thousand-level dotted
/// key crashed the process inside the library; it must refuse that by name and
/// leave every real file alone.
@Suite("config.document.nesting-past-the-ceiling-is-refused-before-the-parser-runs")
struct NestingPastTheCeilingIsRefusedBeforeTheParserRunsTests {
  let reader: any DocumentReading = TOMLDocumentReader()

  // @use-case:config.document.nesting-past-the-ceiling-is-refused-before-the-parser-runs#unit-tests.a-trailing-backslash-does-not-hide-the-next-thousand-segment-key
  @Test(arguments: ["s = '\\'\n", "s = \"\\\\\"\n"])
  func `a trailing backslash does not hide the next thousand segment key`(prefix: String) throws {
    let key = (0 ..< 1000).map { "k\($0)" }.joined(separator: ".")
    let input = prefix + key + " = 1\n"
    // Require the guard first: a broken guard must not crash the parser during RED.
    try #require(NestingGuard.depth(of: input) == 999)
    #expect(throws: Malformed.notTOML("nested 999 levels deep; cowork reads no more than 64")) {
      try reader.read(input)
    }
  }

  // @use-case:end config.document.nesting-past-the-ceiling-is-refused-before-the-parser-runs#unit-tests.a-trailing-backslash-does-not-hide-the-next-thousand-segment-key

  // @use-case:config.document.nesting-past-the-ceiling-is-refused-before-the-parser-runs#unit-tests.a-real-file-is-nowhere-near-the-ceiling
  @Test func `a real file is nowhere near the ceiling`() {
    let text = """
    schema = 1
    [general]
    workers.attachment = "detached"
    [cli.claude]
    args = ["-p", "{task}", "--allowed-tools", "Read", "Write"]
      [cli.claude.env]
      A = "x.y.z.w"     # dots inside a string do not count
    [mcp.m.env]
    B = { c = { d = 1 } }
    """
    #expect(NestingGuard.depth(of: text) <= 4)
    #expect(throws: Never.self) { try NestingGuard.check(text) }
  }

  // @use-case:end config.document.nesting-past-the-ceiling-is-refused-before-the-parser-runs#unit-tests.a-real-file-is-nowhere-near-the-ceiling

  // @use-case:config.document.nesting-past-the-ceiling-is-refused-before-the-parser-runs#unit-tests.a-dotted-key-deeper-than-the-ceiling-is-refused-never-parsed
  @Test(arguments: [66, 200, 1000, 10000])
  func `a dotted key deeper than the ceiling is refused, never parsed`(depth: Int) {
    let key = (0 ..< depth).map { "k\($0)" }.joined(separator: ".")
    #expect(throws: Malformed.self) { try TOMLDocumentReader().read("\(key) = 1") }
  }

  // @use-case:end config.document.nesting-past-the-ceiling-is-refused-before-the-parser-runs#unit-tests.a-dotted-key-deeper-than-the-ceiling-is-refused-never-parsed

  // @use-case:config.document.nesting-past-the-ceiling-is-refused-before-the-parser-runs#unit-tests.inline-tables-nested-deeper-than-the-ceiling-are-refused-never-parsed
  @Test(arguments: [65, 200, 1000])
  func `inline tables nested deeper than the ceiling are refused, never parsed`(depth: Int) {
    let open = String(repeating: "a = {", count: depth)
    let close = String(repeating: "}", count: depth)
    #expect(throws: Malformed.self) { try TOMLDocumentReader().read("\(open) b = 1 \(close)") }
  }

  // @use-case:end config.document.nesting-past-the-ceiling-is-refused-before-the-parser-runs#unit-tests.inline-tables-nested-deeper-than-the-ceiling-are-refused-never-parsed

  // @use-case:config.document.nesting-past-the-ceiling-is-refused-before-the-parser-runs#unit-tests.arrays-nested-deeper-than-the-ceiling-are-refused-never-parsed
  @Test(arguments: [65, 1000])
  func `arrays nested deeper than the ceiling are refused, never parsed`(depth: Int) {
    let text = "a = " + String(repeating: "[", count: depth) + String(repeating: "]", count: depth)
    #expect(throws: Malformed.self) { try TOMLDocumentReader().read(text) }
  }

  // @use-case:end config.document.nesting-past-the-ceiling-is-refused-before-the-parser-runs#unit-tests.arrays-nested-deeper-than-the-ceiling-are-refused-never-parsed

  // @use-case:config.document.nesting-past-the-ceiling-is-refused-before-the-parser-runs#unit-tests.a-table-header-deeper-than-the-ceiling-is-refused
  @Test func `a table header deeper than the ceiling is refused`() {
    let header = "[" + (0 ..< 100).map { "t\($0)" }.joined(separator: ".") + "]"
    #expect(throws: Malformed.self) { try TOMLDocumentReader().read(header) }
  }

  // @use-case:end config.document.nesting-past-the-ceiling-is-refused-before-the-parser-runs#unit-tests.a-table-header-deeper-than-the-ceiling-is-refused

  // @use-case:config.document.nesting-past-the-ceiling-is-refused-before-the-parser-runs#unit-tests.dots-and-brackets-inside-strings-and-comments-do-not-count
  @Test func `dots and brackets inside strings and comments do not count`() {
    let dots = String(repeating: ".", count: 500)
    let brackets = String(repeating: "[", count: 500)
    #expect(NestingGuard.depth(of: "a = \"\(dots)\(brackets)\"") == 0)
    #expect(NestingGuard.depth(of: "a = 1 # \(dots)\(brackets)") == 0)
    #expect(NestingGuard.depth(of: "a = '\(brackets)'") == 0)
  }

  // @use-case:end config.document.nesting-past-the-ceiling-is-refused-before-the-parser-runs#unit-tests.dots-and-brackets-inside-strings-and-comments-do-not-count

  // @use-case:config.document.nesting-past-the-ceiling-is-refused-before-the-parser-runs#unit-tests.the-refusal-names-the-depth-and-the-ceiling
  @Test func `the refusal names the depth and the ceiling`() {
    let key = (0 ..< 100).map { "k\($0)" }.joined(separator: ".")
    do {
      try NestingGuard.check("\(key) = 1")
      Issue.record("not refused")
    } catch {
      #expect(error == .notTOML("nested 99 levels deep; cowork reads no more than 64"))
    }
  }

  // @use-case:end config.document.nesting-past-the-ceiling-is-refused-before-the-parser-runs#unit-tests.the-refusal-names-the-depth-and-the-ceiling

  // @use-case:config.document.nesting-past-the-ceiling-is-refused-before-the-parser-runs#unit-tests.deep-nesting-is-judged-and-past-the-reader-s-ceiling-it-is-refused-never-hung
  @Test(
    .soak,
  ) func `deep nesting is judged, and past the reader's ceiling it is refused, never hung`(
  ) throws {
    let sixty = (0 ..< 60).map { "k\($0)" }.joined(separator: ".")
    let document = try reader.read("schema = 1\n[general]\n\(sixty) = 1")
    #expect(KnownSchemas.shipped.refusals(in: document) == [.unknownKey(at: "general.k0")])

    // Past cowork's own ceiling the text is refused before the parser runs: at
    // a thousand levels the library overflowed the stack and killed the process.
    let thousand = (0 ..< 1000).map { "k\($0)" }.joined(separator: ".")
    #expect(throws: Malformed.self) { try reader.read("schema = 1\n[general]\n\(thousand) = 1") }
  }
  // @use-case:end config.document.nesting-past-the-ceiling-is-refused-before-the-parser-runs#unit-tests.deep-nesting-is-judged-and-past-the-reader-s-ceiling-it-is-refused-never-hung
}
