import CoworkFailures
import CoworkTransport

/// Every case of LockRefusal, built with a detail.
public enum LockRefusalSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case alreadyServed, unreachable
  }

  public static func kind(of failure: LockRefusal) -> Kind {
    switch failure {
    case .alreadyServed: .alreadyServed
    case .unreachable: .unreachable
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> LockRefusal {
    switch kind {
    case .alreadyServed: .alreadyServed(detail)
    case .unreachable: .unreachable(path: detail, reason: detail)
    }
  }
}
