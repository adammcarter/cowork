import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#detach-refusal-word
extension DetachRefusal: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .couldNotTakeSession: .fault("detach.session_untaken")
    case .couldNotSayWhoIsServing: .fault("detach.serving_unwritten")
    }
  }

  public var detail: String? {
    description
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#detach-refusal-word
