import CoworkFailures
import CoworkWorkers

/// Every case of IsolatedHomeRefusal, built with a detail.
public enum IsolatedHomeRefusalSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case recordsUnavailable, identityUnreadable, homeUntrusted, cleanupUnreadable, cleanupUntrusted,
         seedCopyFailed
  }

  public static func kind(of failure: IsolatedHomeRefusal) -> Kind {
    switch failure {
    case .recordsUnavailable: .recordsUnavailable
    case .identityUnreadable: .identityUnreadable
    case .homeUntrusted: .homeUntrusted
    case .cleanupUnreadable: .cleanupUnreadable
    case .cleanupUntrusted: .cleanupUntrusted
    case .seedCopyFailed: .seedCopyFailed
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> IsolatedHomeRefusal {
    switch kind {
    case .recordsUnavailable: .recordsUnavailable
    case .identityUnreadable: .identityUnreadable
    case .homeUntrusted: .homeUntrusted
    case .cleanupUnreadable: .cleanupUnreadable
    case .cleanupUntrusted: .cleanupUntrusted
    case .seedCopyFailed: .seedCopyFailed
    }
  }
}
