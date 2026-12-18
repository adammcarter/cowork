import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#input-failure-word
extension InputFailure: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .closed: .refused("input.closed")
    case .busy: .refused("input.busy")
    case .failed: .fault("input.failed")
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#input-failure-word
