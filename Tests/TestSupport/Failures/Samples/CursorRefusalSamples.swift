import CoworkFailures
import CoworkRegistry

/// Every case of CursorRefusal, built with a detail.
public enum CursorRefusalSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case invalid
  }

  public static func kind(of failure: CursorRefusal) -> Kind {
    switch failure {
    case .invalid: .invalid
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> CursorRefusal {
    switch kind {
    case .invalid: .invalid(detail)
    }
  }
}
