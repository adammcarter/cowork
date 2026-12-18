import CoworkFailures

/// Why a dispatch to a model endpoint could not start.
public enum ProviderRefusal: Error, Equatable, Sendable {
  case unsupportedLaunchChoice
  case workspaceRefused
  case recordCreateFailed
  case outputCreateFailed
  case providerMismatch
}

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#provider-refusal-word
extension ProviderRefusal: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .unsupportedLaunchChoice: .refused("provider.unsupported_launch_choice")
    case .workspaceRefused: .refused("provider.workspace_refused")
    case .recordCreateFailed: .fault("provider.record_create_failed")
    case .outputCreateFailed: .fault("provider.output_create_failed")
    case .providerMismatch: .refused("backend.provider_mismatch")
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#provider-refusal-word
