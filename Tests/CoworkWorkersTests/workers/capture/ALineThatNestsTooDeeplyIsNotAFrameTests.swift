import CoworkConfig
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.capture.a-line-that-nests-too-deeply-is-not-a-frame")
struct ALineThatNestsTooDeeplyIsNotAFrameTests {
  // @use-case:workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.nothing-is-read-from-a-deep-line-and-the-next-one-counts
  @Test(arguments: Self.deepLines)
  func `nothing is read from a deep line, and the next one counts`(deep: Data) {
    var parser: any StreamParsing = StreamParser(mode: .raw, field: "session_id")
    parser.consume(deep + [10])
    #expect(parser.continuation == nil)
    parser.consume(Data((#"{"session_id":"next"}"# + "\n").utf8))
    #expect(parser.continuation == "next")
  }

  // @use-case:end workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.nothing-is-read-from-a-deep-line-and-the-next-one-counts

  // @use-case:workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.a-line-at-the-bound-is-read
  @Test func `a line at the bound is read`() {
    var parser: any StreamParsing = StreamParser(mode: .raw, field: "session_id")
    parser.consume(Data(Self.line(naming: "kept", nesting: 63).utf8) + [10])
    #expect(parser.continuation == "kept")
  }

  // @use-case:end workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.a-line-at-the-bound-is-read

  // @use-case:workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.a-deep-line-in-the-final-step-leaves-no-answer
  @Test func `a deep line in the final step leaves no answer`() {
    var parser: any StreamParsing = StreamParser(mode: .streamJSONSteps, field: nil)
    let part = #""part":{"messageID":"m","type":"text","text":"half"}"#
    let lines = [
      #"{"type":"step_start","part":{"messageID":"m","type":"step-start"}}"#,
      "{\"type\":\"text\",\(part)}",
      "{\"type\":\"text\",\(part),\"value\":\(NestedJSON.objects(100))}",
      #"{"type":"step_finish","part":{"messageID":"m","type":"step-finish","reason":"stop"}}"#,
    ]
    parser.consume(Data(lines.map { $0 + "\n" }.joined().utf8))
    parser.finish()
    #expect(parser.answer == nil)
    #expect(parser.diagnostics == ["stream.result.absent"])
  }

  // @use-case:end workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.a-deep-line-in-the-final-step-leaves-no-answer

  // @use-case:workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.a-deep-document-has-no-result
  @Test func `a deep document has no result`() {
    var parser: any StreamParsing = StreamParser(mode: .jsonField, field: "session_id")
    parser.consume(Data(
      "{\"result\":\"done\",\"session_id\":\"s\",\n\"value\":\(NestedJSON.objects(100))}".utf8,
    ))
    parser.finish()
    #expect(parser.answer == nil)
    #expect(parser.continuation == nil)
    #expect(parser.diagnostics == ["output.json_field.result.absent"])
  }

  // @use-case:end workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.a-deep-document-has-no-result

  // @use-case:workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.a-deep-line-fails-an-acp-session
  @Test func `a deep line fails an ACP session`() async throws {
    let source: any SessionResultReading = ACPSessionDriver(task: "first", cwd: "/tmp")
    let notice =
      "{\"jsonrpc\":\"2.0\",\"method\":\"notice\",\"params\":\(NestedJSON.objects(100))}\n"
    await #expect(throws: SessionDriverFailure.invalidFrame) {
      try await source.receive(Data(notice.utf8), current: MockProtocolWorker())
    }
  }

  // @use-case:end workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.a-deep-line-fails-an-acp-session

  // @use-case:workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.a-deep-journal-line-declares-nothing
  @Test func `a deep journal line declares nothing`() async throws {
    let root = try TemporaryRoot()
    let path = root.url.appending(path: "journal.jsonl").path(percentEncoded: false)
    let entry = #"{"token":"t","turn":1,"outcome":"succeeded""#
    let deep = entry + ",\"value\":\(NestedJSON.objects(100))}\n"
    FileManager.default.createFile(
      atPath: path,
      contents: Data(deep.utf8),
      attributes: [.posixPermissions: 0o600],
    )
    let journal = try FileTurnJournal(path: path, token: "t")
    #expect(try await journal.result(turn: 1) == nil)
  }
  // @use-case:end workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.a-deep-journal-line-declares-nothing
}

private extension ALineThatNestsTooDeeplyIsNotAFrameTests {
  static let deepLines = [
    Data(line(naming: "deep", nesting: 100).utf8),
    NestedJSON.utf16(line(naming: "deep", nesting: 100)),
  ]

  /// One frame naming a handle, a level deeper than the value it carries.
  static func line(naming handle: String, nesting levels: Int) -> String {
    #"{"text":"∀","session_id":"\#(handle)","value":\#(NestedJSON.objects(levels))}"#
  }
}
