import CoworkFailures
import Testing

extension AFailureCrossesAsAWordAndAnIdTests {
  // @use-case:registry.cross-process.a-failure-crosses-as-a-word-and-an-id#unit-tests.bad-the-detail-is-one-escaped-line
  @Test(arguments: [
    ("\u{1B}[31m", #"\u{1B}[31m"#),
    ("a\u{0}b", #"a\u{0}b"#),
    ("one\ntwo", #"one\u{A}two"#),
    ("\u{202E}gnp.exe", #"\u{202E}gnp.exe"#),
    (#"back\slash"#, #"back\\slash"#),
  ])
  func `a failure line carries the word, the id and the detail escaped on one line`(
    hostile: String,
    escaped: String,
  ) {
    let line = FailureLine.of(Hostile(detail: "at /tmp/x: " + hostile))

    #expect(line == "cowork: error unreadable id=d_X detail=at /tmp/x: " + escaped)
    #expect(!line.contains("\n"))
  }

  // @use-case:end registry.cross-process.a-failure-crosses-as-a-word-and-an-id#unit-tests.bad-the-detail-is-one-escaped-line

  // @use-case:registry.cross-process.a-failure-crosses-as-a-word-and-an-id#unit-tests.bad-a-long-detail-is-cut-to-the-bound
  @Test(arguments: [
    FailureLine.detailBytes - 1,
    FailureLine.detailBytes,
    FailureLine.detailBytes + 1,
    100_000
  ])
  func `a long detail is cut to the bound and says it was cut`(length: Int) {
    let line = FailureLine.of(Hostile(detail: String(repeating: "\u{1B}", count: length)))

    let detail = String(line.split(separator: "detail=", maxSplits: 1)[1])
    #expect(detail.utf8.count <= FailureLine.detailBytes)
    let escapeWidth = HostileScalars.width(of: "\u{1B}" as Unicode.Scalar)
    #expect(detail.hasSuffix("…") == (length * escapeWidth > FailureLine.detailBytes))
  }
  // @use-case:end registry.cross-process.a-failure-crosses-as-a-word-and-an-id#unit-tests.bad-a-long-detail-is-cut-to-the-bound
}

private struct Hostile: FailureNaming {
  let word = FailureWord.fault("unreadable")
  let subject: String? = "d_X"
  let detail: String?
}
