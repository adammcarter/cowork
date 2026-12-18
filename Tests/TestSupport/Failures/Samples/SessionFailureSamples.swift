import CoworkFailures
import CoworkTools

/// Every case of SessionFailure, built with a detail.
public enum SessionFailureSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case taskCancelled, daemonUnreachable, daemonLost, workerIdentityMissing, unexpectedAnswer,
         introductionFailed
  }

  public static func kind(of failure: SessionFailure) -> Kind {
    switch failure {
    case .taskCancelled: .taskCancelled
    case .daemonUnreachable: .daemonUnreachable
    case .daemonLost: .daemonLost
    case .workerIdentityMissing: .workerIdentityMissing
    case .unexpectedAnswer: .unexpectedAnswer
    case .introductionFailed: .introductionFailed
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> SessionFailure {
    switch kind {
    case .taskCancelled: .taskCancelled
    case .daemonUnreachable: .daemonUnreachable
    case .daemonLost: .daemonLost(SampleSubjects.dispatch)
    case .workerIdentityMissing: .workerIdentityMissing
    case .unexpectedAnswer: .unexpectedAnswer
    case .introductionFailed: .introductionFailed(detail)
    }
  }
}
