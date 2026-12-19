import CoworkConfig
import CoworkFailures

/// Every case of Malformed, built with a detail.
public enum MalformedSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case notTOML
  }

  public static func kind(of failure: Malformed) -> Kind {
    switch failure {
    case .notTOML: .notTOML
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> Malformed {
    switch kind {
    case .notTOML: .notTOML(detail)
    }
  }
}
