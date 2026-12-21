import CoworkConfig
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.capture.a-resume-handle-starts-with-a-letter-or-digit")
struct AResumeHandleStartsWithALetterOrDigitTests {
  // @use-case:workers.capture.a-resume-handle-starts-with-a-letter-or-digit#unit-tests.any-other-first-character-is-not-a-handle
  @Test(arguments: ["--resume-all", "-r", " h1", "/tmp/h1", "_h1", "雪", "\n"])
  func `any other first character is not a handle`(value: String) throws {
    var parser: any StreamParsing = StreamParser(mode: .raw, field: "session_id")
    try parser.consume(Self.naming("first"))
    try parser.consume(Self.naming(value))
    #expect(parser.continuation == "first")
  }

  // @use-case:end workers.capture.a-resume-handle-starts-with-a-letter-or-digit#unit-tests.any-other-first-character-is-not-a-handle

  // @use-case:workers.capture.a-resume-handle-starts-with-a-letter-or-digit#unit-tests.a-handle-is-kept-exactly-as-written
  @Test(arguments: [
    "h", "9f", "ses_000000000001AAAA", "00000000-0000-7000-8000-000000000001", "opaque/雪",
  ])
  func `a handle is kept exactly as written`(value: String) throws {
    var parser: any StreamParsing = StreamParser(mode: .raw, field: "session_id")
    try parser.consume(Self.naming(value))
    #expect(parser.continuation == value)
  }
  // @use-case:end workers.capture.a-resume-handle-starts-with-a-letter-or-digit#unit-tests.a-handle-is-kept-exactly-as-written
}

private extension AResumeHandleStartsWithALetterOrDigitTests {
  static func naming(_ handle: String) throws -> Data {
    try JSONSerialization.data(withJSONObject: ["session_id": handle]) + [10]
  }
}
