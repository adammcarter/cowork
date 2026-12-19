import CoworkContract
import CoworkFailures

/// Every case of LedgerFailure, built with a detail.
public enum LedgerFailureSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case invalidID, notFound, storage, invalidLimit, invalidOffset
  }

  public static func kind(of failure: LedgerFailure) -> Kind {
    switch failure {
    case .invalidID: .invalidID
    case .notFound: .notFound
    case .storage: .storage
    case .invalidLimit: .invalidLimit
    case .invalidOffset: .invalidOffset
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> LedgerFailure {
    switch kind {
    case .invalidID: .invalidID
    case .notFound: .notFound(SampleSubjects.dispatch)
    case .storage: .storage(.unwritable(SampleSubjects.dispatch, detail))
    case .invalidLimit: .invalidLimit
    case .invalidOffset: .invalidOffset
    }
  }
}
