import CoworkFailures
import Testing

@Suite("tools.rendering.no-failure-detail-reaches-the-client")
struct NoFailureDetailReachesTheClientTests {
  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.an-error-with-no-word-is-unworded
  @Test
  func `an error with no word is said as failure.unworded and keeps its text as detail`() {
    let failure = UnwordedFailure.naming(Wordless.atPath("/Users/someone/.cowork/x"))

    #expect(failure.said == SaidFailure(word: .unworded, id: nil))
    #expect(failure.detail?.contains("/Users/someone/.cowork/x") == true)
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.an-error-with-no-word-is-unworded

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-worded-error-says-its-own-word
  @Test
  func `an error that has a word is said as itself`() {
    let failure = UnwordedFailure.naming(Worded())

    #expect(failure.said == SaidFailure(word: .refused("cancel.not_owned"), id: "d_X"))
  }
  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-worded-error-says-its-own-word
}

private extension NoFailureDetailReachesTheClientTests {
  enum Wordless: Error {
    case atPath(String)
  }

  struct Worded: FailureNaming {
    let word = FailureWord.refused("cancel.not_owned")
    let subject: String? = "d_X"
  }
}
