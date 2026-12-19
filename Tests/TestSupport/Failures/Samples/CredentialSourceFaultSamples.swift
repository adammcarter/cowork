import CoworkConfig
import CoworkFailures

/// Every case of CredentialSourceFault, built with a detail.
public enum CredentialSourceFaultSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case untrusted, tooLarge, unreadable, malformed
  }

  public static func kind(of failure: CredentialSourceFault) -> Kind {
    switch failure {
    case .untrusted: .untrusted
    case .tooLarge: .tooLarge
    case .unreadable: .unreadable
    case .malformed: .malformed
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> CredentialSourceFault {
    switch kind {
    case .untrusted: .untrusted(path: detail, reason: detail)
    case .tooLarge: .tooLarge(path: detail, bytes: 2, ceiling: 1)
    case .unreadable: .unreadable(path: detail, reason: detail)
    case .malformed: .malformed(path: detail, line: 3, fault: detail)
    }
  }
}
