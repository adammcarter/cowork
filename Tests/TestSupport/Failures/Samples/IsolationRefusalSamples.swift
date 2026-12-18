import CoworkFailures
import CoworkWorkers

/// Every case of IsolationRefusal, built with a detail.
public enum IsolationRefusalSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case seedUntrusted, seedOversized, configurationRemoved, invalidVariable, identityUnavailable,
         prepareFailed
  }

  public static func kind(of failure: IsolationRefusal) -> Kind {
    switch failure {
    case .seedUntrusted: .seedUntrusted
    case .seedOversized: .seedOversized
    case .configurationRemoved: .configurationRemoved
    case .invalidVariable: .invalidVariable
    case .identityUnavailable: .identityUnavailable
    case .prepareFailed: .prepareFailed
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> IsolationRefusal {
    switch kind {
    case .seedUntrusted: .seedUntrusted
    case .seedOversized: .seedOversized
    case .configurationRemoved: .configurationRemoved
    case .invalidVariable: .invalidVariable
    case .identityUnavailable: .identityUnavailable
    case .prepareFailed: .prepareFailed(detail)
    }
  }
}
