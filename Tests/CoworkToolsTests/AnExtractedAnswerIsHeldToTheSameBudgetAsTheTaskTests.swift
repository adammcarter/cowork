import CoworkRecords
import CoworkToolKit
import Foundation
import Testing
import TestSupport
@testable import CoworkTools

/// The extracted answer is a worker's own words, of no fixed length, and it
/// reaches the same two surfaces the task does: one record read on purpose, and
/// a page of many rows. It went out whole and unrendered on both for a while,
/// so a single long answer could spend a page's entire ceiling and a caller
/// reading a list paid for every worker's prose at once.
struct AnExtractedAnswerIsHeldToTheSameBudgetAsTheTaskTests {
  @Test func `a long answer is cut to the head budget when one record is read`() {
    let fields = StatusAnswer.fields(Self.record(answer: Self.long))

    let bytes = Self.display(fields).utf8.count
    #expect(bytes <= StatusProjection.taskHeadBytes + Self.framing)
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

    #expect(fields["answer-display"] == .null)
    #expect(fields["answer-bound-by"] == "unavailable")
  }

  @Test(arguments: ["\u{1B}]0;title\u{7}", "line\nbreak", "\u{202E}drawkcab"])
  func `a hostile answer is escaped like every other worker string`(answer: String) {
    let display = Self.display(StatusAnswer.fields(Self.record(answer: answer)))

    #expect(!display.contains("\u{1B}"))
    #expect(!display.contains("\u{202E}"))
    #expect(!display.dropFirst().dropLast().contains("\n"))
  }
}

private extension AnExtractedAnswerIsHeldToTheSameBudgetAsTheTaskTests {
  /// Quotes and any escaping the renderer adds around the content itself.
  static let framing = 64
  static let long = String(repeating: "answer ", count: 4096)

  static func record(answer: String?) -> Record {
    var record = ToolsRig.record
    record.outputRule = "stream_json_result"
    record.ending = Ending(state: .succeeded, at: Date(), answer: answer)
    return record
  }

  /// A rendered field is `.display`, the renderer's own case, not a plain
  /// string: it has already been escaped for a terminal on its way out.
  static func display(_ fields: [String: JSON]) -> String {
    switch fields["answer-display"] {
    case let .display(text): text
    case let .string(text): text
    default: ""
    }
  }
}
