import CoworkFailures
import CoworkRecords

/// Every case of OutputCeilingFailure, built with a detail.
public enum OutputCeilingFailureSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case negative, exceedsCommitment
  }

  public static func kind(of failure: OutputCeilingFailure) -> Kind {
    switch failure {
    case .negative: .negative
    case .exceedsCommitment: .exceedsCommitment
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> OutputCeilingFailure {
    switch kind {
    case .negative: .negative(name: detail, value: -1)
    case .exceedsCommitment: .exceedsCommitment(
        name: detail,
        value: 2,
        commitment: detail,
        allowed: 1,
      )
    }
  }
}
