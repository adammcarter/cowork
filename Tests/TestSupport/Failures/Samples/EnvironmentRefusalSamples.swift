import CoworkFailures
import CoworkWorkers

/// Every case of EnvironmentRefusal, built with a detail.
public enum EnvironmentRefusalSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case credentialUnavailable, credentialSource, protectedVariable, invalidVariable,
         providerNotFronted, unknownProvider
  }

  public static func kind(of failure: EnvironmentRefusal) -> Kind {
    switch failure {
    case .credentialUnavailable: .credentialUnavailable
    case .credentialSource: .credentialSource
    case .protectedVariable: .protectedVariable
    case .invalidVariable: .invalidVariable
    case .providerNotFronted: .providerNotFronted
    case .unknownProvider: .unknownProvider
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> EnvironmentRefusal {
    switch kind {
    case .credentialUnavailable: .credentialUnavailable(variable: detail)
    case .credentialSource: .credentialSource(.unreadable(path: detail, reason: detail))
    case .protectedVariable: .protectedVariable(variable: detail)
    case .invalidVariable: .invalidVariable(variable: detail)
    case .providerNotFronted: .providerNotFronted(detail)
    case .unknownProvider: .unknownProvider(detail)
    }
  }
}
