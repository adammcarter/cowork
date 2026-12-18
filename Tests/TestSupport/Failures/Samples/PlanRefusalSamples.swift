import CoworkFailures
import CoworkWorkers

/// Every case of PlanRefusal, built with a detail.
public enum PlanRefusalSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case executableNotAbsolute, verdictRuleUnsupported, standingTextMissing,
         workspaceProvisioningUnavailable, detachedOutputUnavailable
  }

  public static func kind(of failure: PlanRefusal) -> Kind {
    switch failure {
    case .executableNotAbsolute: .executableNotAbsolute
    case .verdictRuleUnsupported: .verdictRuleUnsupported
    case .standingTextMissing: .standingTextMissing
    case .workspaceProvisioningUnavailable: .workspaceProvisioningUnavailable
    case .detachedOutputUnavailable: .detachedOutputUnavailable
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> PlanRefusal {
    switch kind {
    case .executableNotAbsolute: .executableNotAbsolute(detail)
    case .verdictRuleUnsupported: .verdictRuleUnsupported
    case .standingTextMissing: .standingTextMissing
    case .workspaceProvisioningUnavailable: .workspaceProvisioningUnavailable
    case .detachedOutputUnavailable: .detachedOutputUnavailable
    }
  }
}
