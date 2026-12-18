import CoworkFailures

/// Why a private home could not be made, inherited or cleaned.
public enum IsolatedHomeRefusal: Error, Equatable, Sendable {
  case recordsUnavailable
  case identityUnreadable
  case homeUntrusted
  case cleanupUnreadable
  case cleanupUntrusted
  case seedCopyFailed
}

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#isolated-home-refusal-word
extension IsolatedHomeRefusal: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .recordsUnavailable: .fault("isolation.records_unavailable")
    case .identityUnreadable: .fault("isolation.identity_unreadable")
    case .homeUntrusted: .fault("isolation.home_untrusted")
    case .cleanupUnreadable: .fault("isolation.cleanup_unreadable")
    case .cleanupUntrusted: .fault("isolation.cleanup_untrusted")
    case .seedCopyFailed: .fault("isolation.seed_copy_failed")
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#isolated-home-refusal-word
