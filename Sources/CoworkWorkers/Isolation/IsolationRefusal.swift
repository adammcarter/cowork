import CoworkFailures

/// Why a row's isolation could not be set up for a launch.
public enum IsolationRefusal: Error, Equatable, Sendable {
  case seedUntrusted
  case seedOversized
  case configurationRemoved
  case invalidVariable
  case identityUnavailable
  case prepareFailed(String)
}

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#isolation-refusal-word
extension IsolationRefusal: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .seedUntrusted: .refused("isolation.seed_untrusted")
    case .seedOversized: .refused("isolation.seed_oversized")
    case .configurationRemoved: .refused("isolation.configuration_removed")
    case .invalidVariable: .refused("isolation.invalid_variable")
    case .identityUnavailable: .fault("isolation.identity_unavailable")
    case .prepareFailed: .fault("isolation.prepare_failed")
    }
  }

  public var detail: String? {
    switch self {
    case let .prepareFailed(text): text
    default: nil
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#isolation-refusal-word
