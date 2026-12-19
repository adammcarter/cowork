import CoworkFailures
import CoworkToolKit
import Testing
import TestSupport

@Suite("tools.rendering.no-failure-detail-reaches-the-client")
struct NoFailureDetailReachesTheClientTests {
  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.the-answer-is-the-word
  @Test(arguments: FailureCatalogue.all.map(\.typeName))
  func `the answer is whose it is, the word and the id, and nothing of the detail`(
    typeName: String,
  ) throws {
    let catalogued = try #require(FailureCatalogue.all.first { $0.typeName == typeName })

    for sample in catalogued.samples(detail: Self.hostile) {
      let named = "\(typeName).\(sample.caseName)"
      let said = sample.failure.said
      let answer = ToolResult(said: said).value

      let text = try #require(answer["content"][0]["text"].string, "\(named)")
      #expect(text == Self.expected(said), "\(named)")
      #expect(answer["isError"] == true, "\(named)")
      #expect(answer["structuredContent"] == .null, "\(named)")
      #expect(answer["content"].array?.count == 1, "\(named)")
      for fragment in Self.fragments {
        #expect(!text.contains(fragment), "\(named) carries \(fragment)")
      }
    }
  }
  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.the-answer-is-the-word
}

private extension NoFailureDetailReachesTheClientTests {
  static let hostile = "/Users/someone/.cowork/records/x CoworkRecords.RecordStoreFailure "
    + "\u{1B}[31m\nsecond line"

  /// Pieces of the detail that would survive any escaping on the way out.
  static let fragments = [
    "/Users/someone",
    "CoworkRecords.RecordStoreFailure",
    "second line",
    "\u{1B}",
  ]

  static func expected(_ said: SaidFailure) -> String {
    "\(said.word.kind.rawValue): \(said.word.text)" + (said.id.map { " id=\($0)" } ?? "")
  }
}
