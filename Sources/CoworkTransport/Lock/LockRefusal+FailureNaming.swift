import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#lock-refusal-word
extension LockRefusal: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .alreadyServed: .refused("lock.already_served")
    case .unreachable: .fault("lock.unreachable")
    }
  }

  public var detail: String? {
    description
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#lock-refusal-word
