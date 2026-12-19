import CoworkFailures

/// Why a row and a request could not be planned into a process.
public enum PlanRefusal: Error, Equatable, Sendable {
  case executableNotAbsolute(String)
  case verdictRuleUnsupported
  case standingTextMissing
  case workspaceProvisioningUnavailable
  case detachedOutputUnavailable
}

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#plan-refusal-word
extension PlanRefusal: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .executableNotAbsolute: .refused("executable.not_absolute")
    case .verdictRuleUnsupported: .refused("verdict.stop_reason_unsupported")
    case .standingTextMissing: .refused("standing.text_missing")
    case .workspaceProvisioningUnavailable: .fault("workspace.provisioning_unavailable")
    case .detachedOutputUnavailable: .fault("detached.output_unavailable")
    }
  }

  public var detail: String? {
    switch self {
    case let .executableNotAbsolute(text): text
    default: nil
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#plan-refusal-word
