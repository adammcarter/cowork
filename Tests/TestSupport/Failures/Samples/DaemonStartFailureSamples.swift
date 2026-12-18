import CoworkCLI
import CoworkFailures

/// Every case of DaemonStartFailure, built with a detail.
public enum DaemonStartFailureSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case exited, unavailable, spawnFailed, startupFailed, executableUnknown
  }

  public static func kind(of failure: DaemonStartFailure) -> Kind {
    switch failure {
    case .exited: .exited
    case .unavailable: .unavailable
    case .spawnFailed: .spawnFailed
    case .startupFailed: .startupFailed
    case .executableUnknown: .executableUnknown
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> DaemonStartFailure {
    switch kind {
    case .exited: .exited(78)
    case .unavailable: .unavailable
    case .spawnFailed: .spawnFailed(2)
    case .startupFailed: .startupFailed(detail)
    case .executableUnknown: .executableUnknown
    }
  }
}
