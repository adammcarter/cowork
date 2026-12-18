import CoworkFailures
import CoworkWorkers

/// Every case of ProviderRefusal, built with a detail.
public enum ProviderRefusalSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case unsupportedLaunchChoice, workspaceRefused, recordCreateFailed, outputCreateFailed,
         providerMismatch
  }

  public static func kind(of failure: ProviderRefusal) -> Kind {
    switch failure {
    case .unsupportedLaunchChoice: .unsupportedLaunchChoice
    case .workspaceRefused: .workspaceRefused
    case .recordCreateFailed: .recordCreateFailed
    case .outputCreateFailed: .outputCreateFailed
    case .providerMismatch: .providerMismatch
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> ProviderRefusal {
    switch kind {
    case .unsupportedLaunchChoice: .unsupportedLaunchChoice
    case .workspaceRefused: .workspaceRefused
    case .recordCreateFailed: .recordCreateFailed
    case .outputCreateFailed: .outputCreateFailed
    case .providerMismatch: .providerMismatch
    }
  }
}
