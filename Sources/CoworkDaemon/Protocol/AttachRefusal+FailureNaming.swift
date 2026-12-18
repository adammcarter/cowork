import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#attach-refusal-word
extension AttachRefusal: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .hungUpBeforeSayingWhoItWas: .refused("attach.hung_up")
    case .saidTooMuchBeforeItsFirstNewline: .refused("attach.no_first_line")
    case .saidSomethingThatIsNotAHello: .refused("attach.not_a_hello")
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#attach-refusal-word
