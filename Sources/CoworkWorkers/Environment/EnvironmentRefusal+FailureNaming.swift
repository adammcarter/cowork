import CoworkConfig
import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#environment-refusal-word
extension EnvironmentRefusal: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .credentialUnavailable: .fault("credential_unavailable")
    case let .credentialSource(inner): inner.word
    case .protectedVariable: .refused("environment.protected_variable")
    case .invalidVariable: .refused("environment.invalid_variable")
    case .providerNotFronted: .refused("backend.provider_not_fronted")
    case .unknownProvider: .refused("backend.unavailable")
    }
  }

  public var subject: String? {
    guard case let .credentialSource(inner) = self else { return nil }
    return inner.subject
  }

  public var detail: String? {
    switch self {
    case let .credentialUnavailable(variable), let .protectedVariable(variable),
         let .invalidVariable(variable):
      variable
    case let .credentialSource(inner): inner.detail
    case let .providerNotFronted(provider), let .unknownProvider(provider): provider
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#environment-refusal-word
