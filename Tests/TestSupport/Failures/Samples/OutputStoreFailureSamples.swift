import CoworkContract
import CoworkFailures

/// Every case of OutputStoreFailure, built with a detail.
public enum OutputStoreFailureSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case noSuchDispatch, alreadySealed, notSealed, retentionRefused, unreadable, unwritable
  }

  public static func kind(of failure: OutputStoreFailure) -> Kind {
    switch failure {
    case .noSuchDispatch: .noSuchDispatch
    case .alreadySealed: .alreadySealed
    case .notSealed: .notSealed
    case .retentionRefused: .retentionRefused
    case .unreadable: .unreadable
    case .unwritable: .unwritable
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> OutputStoreFailure {
    let id = SampleSubjects.dispatch
    return switch kind {
    case .noSuchDispatch: .noSuchDispatch(id)
    case .alreadySealed: .alreadySealed(id)
    case .notSealed: .notSealed(id)
    case .retentionRefused: .retentionRefused(id, detail)
    case .unreadable: .unreadable(id, detail)
    case .unwritable: .unwritable(id, detail)
    }
  }
}
