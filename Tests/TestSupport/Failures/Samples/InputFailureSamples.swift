import CoworkFailures
import CoworkWorkers

/// Every case of InputFailure, built with a detail.
public enum InputFailureSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case closed, busy, failed
  }

  public static func kind(of failure: InputFailure) -> Kind {
    switch failure {
    case .closed: .closed
    case .busy: .busy
    case .failed: .failed
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> InputFailure {
    switch kind {
    case .closed: .closed
    case .busy: .busy
    case .failed: .failed
    }
  }
}
