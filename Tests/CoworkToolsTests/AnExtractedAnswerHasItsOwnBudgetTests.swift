import CoworkContract
import CoworkToolKit
import Foundation
import Testing
import TestSupport
@testable import CoworkTools

/// The extracted answer is a worker's own words, of no fixed length, and it
/// reaches two surfaces: one record read on purpose, where it is what the caller
/// came for and has a budget of its own sized for real answers, and a page of
/// many rows, where it is held to the task preview so one long answer cannot
/// spend the whole page.
struct AnExtractedAnswerHasItsOwnBudgetTests {
  @Test func `a long answer is cut to its own budget when one record is read`() {
    let fields = StatusAnswer.fields(Self.record(answer: Self.long))

    let bytes = Self.display(fields).utf8.count
    #expect(bytes <= StatusProjection.answerBytes)
    #expect(bytes > StatusProjection.taskHeadBytes)
    #expect(fields["answer-truncated"] == .bool(true))
    #expect(fields["answer-bytes"] == .integer(Int64(Self.long.utf8.count)))
  }

  /// A row in a page competes with every other row, so the budget is the
  /// smaller one — the same rule the task preview already follows.
  @Test func `a long answer is cut harder in a page of rows`() {
    let page = Self.display(StatusAnswer.fields(Self.record(answer: Self.long), preview: true))
    let one = Self.display(StatusAnswer.fields(Self.record(answer: Self.long)))

    #expect(page.utf8.count <= StatusProjection.taskPreviewBytes + Self.framing)
    #expect(page.utf8.count < one.utf8.count)
  }

  @Test func `a short answer passes through whole and says it was not cut`() {
    let fields = StatusAnswer.fields(Self.record(answer: "PONG"))

    #expect(Self.display(fields).contains("PONG"))
    #expect(fields["answer-truncated"] == .bool(false))
  }

  /// Absent as a value, never as a key: a caller has to be able to tell "this
  /// row extracted nothing" from "this build does not report an answer".
  @Test func `a record with no answer reports the key as null`() {
    let fields = StatusAnswer.fields(Self.record(answer: nil))

    #expect(fields["answer"] == .null)
    #expect(fields["answer-bound-by"] == "unavailable")
  }

  @Test(arguments: ["\u{1B}]0;title\u{7}", "line\r\nbreak", "\u{202E}drawkcab"])
  func `a hostile answer is escaped like every other worker string`(answer: String) {
    let display = Self.display(StatusAnswer.fields(Self.record(answer: answer)))

    #expect(!display.unicodeScalars.contains { [0x1B, 0x07, 0x0D, 0x202E].contains($0.value) })
  }

  /// A line break or a tab is layout, not an attack, inside a JSON string.
  @Test func `line breaks and tabs in an answer travel as themselves`() {
    let display = Self.display(StatusAnswer.fields(Self.record(answer: "one\n\ttwo")))

    #expect(display == "one\n\ttwo")
  }
}

private extension AnExtractedAnswerHasItsOwnBudgetTests {
  /// Quotes and any escaping the renderer adds around the content itself.
  static let framing = 64
  static let long = String(repeating: "answer ", count: 8192)

  static func record(answer: String?) -> Record {
    var record = ToolsRig.record
    record.outputRule = "stream_json_result"
    record.ending = Ending(state: .succeeded, at: Date(), answer: answer)
    return record
  }

  /// A rendered field is `.display`, the renderer's own case, not a plain
  /// string: it has already been escaped for a terminal on its way out.
  static func display(_ fields: [String: JSON]) -> String {
    switch fields["answer"] {
    case let .display(text): text
    case let .string(text): text
    default: ""
    }
  }
}
