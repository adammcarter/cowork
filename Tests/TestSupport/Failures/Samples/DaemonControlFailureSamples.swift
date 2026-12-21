import CoworkCLI
import CoworkFailures

/// Every case of DaemonControlFailure, built with a detail.
public enum DaemonControlFailureSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case stopTimedOut, socketUnavailable, connectFailed, peerUnidentified, identityUnverified,
         peerNotOurs, signalFailed
  }

  public static func kind(of failure: DaemonControlFailure) -> Kind {
    switch failure {
    case .stopTimedOut: .stopTimedOut
    case .socketUnavailable: .socketUnavailable
    case .connectFailed: .connectFailed
    case .peerUnidentified: .peerUnidentified
    case .identityUnverified: .identityUnverified
    case .peerNotOurs: .peerNotOurs
    case .signalFailed: .signalFailed
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> DaemonControlFailure {
    switch kind {
    case .stopTimedOut: .stopTimedOut
    case .socketUnavailable: .socketUnavailable(2)
    case .connectFailed: .connectFailed(path: detail, errno: 2)
    case .peerUnidentified: .peerUnidentified
    case .identityUnverified: .identityUnverified
    case .peerNotOurs: .peerNotOurs(1)
    case .signalFailed: .signalFailed(1)
    }
  }
}
