import CoworkBackends
import CoworkFailures

/// Every case of BackendFailure. It holds no text, so the detail is unused.
///
/// Both switches are getters, as the type's own `word` is: a function with a
/// case per line counts every case against its complexity, and the switch has
/// to name every case for the compiler to hold the walk complete.
public enum BackendFailureSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case unknownBackend, modelsUnavailable, proofUnavailable, credentialUnavailable,
         credentialSource, malformedBody, incompleteListing, responseTooLarge, timeout, cancelled,
         notStarted, noAnswer, commandFailed, httpError, invalidEndpoint, workspaceFailed,
         cleanupFailed
  }

  public static func kind(of failure: BackendFailure) -> Kind {
    failure.sampleKind
  }

  public static func sample(
    _ kind: Kind,
    detail _: String,
  ) -> BackendFailure {
    kind.failure
  }
}

private extension BackendFailure {
  var sampleKind: BackendFailureSamples.Kind {
    switch self {
    case .unknownBackend: .unknownBackend
    case .modelsUnavailable: .modelsUnavailable
    case .proofUnavailable: .proofUnavailable
    case .credentialUnavailable: .credentialUnavailable
    case .credentialSource: .credentialSource
    case .malformedBody: .malformedBody
    case .incompleteListing: .incompleteListing
    case .responseTooLarge: .responseTooLarge
    case .timeout: .timeout
    case .cancelled: .cancelled
    case .notStarted: .notStarted
    case .noAnswer: .noAnswer
    case .commandFailed: .commandFailed
    case .httpError: .httpError
    case .invalidEndpoint: .invalidEndpoint
    case .workspaceFailed: .workspaceFailed
    case .cleanupFailed: .cleanupFailed
    }
  }
}

private extension BackendFailureSamples.Kind {
  var failure: BackendFailure {
    switch self {
    case .unknownBackend: .unknownBackend
    case .modelsUnavailable: .modelsUnavailable
    case .proofUnavailable: .proofUnavailable
    case .credentialUnavailable: .credentialUnavailable
    case .credentialSource: .credentialSource
    case .malformedBody: .malformedBody
    case .incompleteListing: .incompleteListing
    case .responseTooLarge: .responseTooLarge
    case .timeout: .timeout
    case .cancelled: .cancelled
    case .notStarted: .notStarted
    case .noAnswer: .noAnswer
    case .commandFailed: .commandFailed
    case .httpError: .httpError
    case .invalidEndpoint: .invalidEndpoint
    case .workspaceFailed: .workspaceFailed
    case .cleanupFailed: .cleanupFailed
    }
  }
}
