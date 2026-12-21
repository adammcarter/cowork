import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("workers.capture.a-line-that-nests-too-deeply-is-not-a-frame")
struct ALineThatNestsTooDeeplyIsNotAFrameTests {
  // @use-case:workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.sixty-four-levels-are-read-and-sixty-five-are-not
  @Test func `sixty-four levels are read and sixty-five are not`() {
    #expect(JSONNesting.isWithinBound(Data(NestedJSON.objects(64).utf8)))
    #expect(!JSONNesting.isWithinBound(Data(NestedJSON.objects(65).utf8)))
    #expect(JSONNesting.isWithinBound(Data(NestedJSON.arrays(64).utf8)))
    #expect(!JSONNesting.isWithinBound(Data(NestedJSON.arrays(65).utf8)))
  }

  // @use-case:end workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.sixty-four-levels-are-read-and-sixty-five-are-not

  // @use-case:workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.a-bracket-inside-a-string-counts-for-nothing
  @Test(arguments: [
    #"{"text":"\#(String(repeating: "[{", count: 200))"}"#,
    #"{"text":"quoted \" then \#(String(repeating: "[", count: 200))"}"#,
    "[" + Array(repeating: "[]", count: 200).joined(separator: ",") + "]",
    "",
  ])
  func `a bracket inside a string counts for nothing`(line: String) {
    #expect(JSONNesting.isWithinBound(Data(line.utf8)))
  }

  // @use-case:end workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.a-bracket-inside-a-string-counts-for-nothing

  // @use-case:workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.a-line-that-is-not-utf-8-is-not-within-the-bound
  @Test func `a line that is not UTF-8 is not within the bound`() {
    let deep = #"{"text":"∀","value":\#(NestedJSON.objects(100))}"#
    #expect(!JSONNesting.isWithinBound(NestedJSON.utf16(deep)))
    #expect(!JSONNesting.isWithinBound(NestedJSON.utf16("{}")))
  }
  // @use-case:end workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.a-line-that-is-not-utf-8-is-not-within-the-bound
}
