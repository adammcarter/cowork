import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#framing-refusal-word
extension FramingRefusal: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .aLineTooLongToBeAMessage: .refused("frame.too_long")
    case .bytesThatAreNotText: .refused("frame.not_text")
    case .notSomethingCoworkSays: .refused("frame.not_cowork")
    }
  }

  public var detail: String? {
    switch self {
    case let .aLineTooLongToBeAMessage(bytes), let .bytesThatAreNotText(bytes): "\(bytes) bytes"
    case let .notSomethingCoworkSays(said): said
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#framing-refusal-word
