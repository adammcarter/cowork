import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#output-ceiling-failure-word
extension OutputCeilingFailure: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .negative: .fault("retention.negative")
    case .exceedsCommitment: .fault("retention.exceeds_commitment")
    }
  }

  public var detail: String? {
    switch self {
    case let .negative(name, value): "\(name) = \(value)"
    case let .exceedsCommitment(name, value, commitment, allowed):
      "\(name) = \(value) exceeds \(commitment), which allows \(allowed)"
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#output-ceiling-failure-word
