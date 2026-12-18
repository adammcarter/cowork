import CoworkConfig
import CoworkFailures

/// Every case of RoleFailure, built with a detail.
public enum RoleFailureSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case notOwned, malformed, invalidSlot, invalidTemplate, unreadable
  }

  public static func kind(of failure: RoleFailure) -> Kind {
    switch failure {
    case .notOwned: .notOwned
    case .malformed: .malformed
    case .invalidSlot: .invalidSlot
    case .invalidTemplate: .invalidTemplate
    case .unreadable: .unreadable
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> RoleFailure {
    switch kind {
    case .notOwned: .notOwned
    case .malformed: .malformed
    case .invalidSlot: .invalidSlot
    case .invalidTemplate: .invalidTemplate
    case .unreadable: .unreadable
    }
  }
}
