import CoworkContract
import CoworkFailures

/// Every case of RecordStoreFailure, built with a detail.
public enum RecordStoreFailureSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case alreadyExists, notFound, alreadyEnded, alreadyCompleted, stillRunning, uncompleted,
         custodyHeld, unreadable, unwritable
  }

  public static func kind(of failure: RecordStoreFailure) -> Kind {
    switch failure {
    case .alreadyExists: .alreadyExists
    case .notFound: .notFound
    case .alreadyEnded: .alreadyEnded
    case .alreadyCompleted: .alreadyCompleted
    case .stillRunning: .stillRunning
    case .uncompleted: .uncompleted
    case .custodyHeld: .custodyHeld
    case .unreadable: .unreadable
    case .unwritable: .unwritable
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> RecordStoreFailure {
    let id = SampleSubjects.dispatch
    return switch kind {
    case .alreadyExists: .alreadyExists(id)
    case .notFound: .notFound(id)
    case .alreadyEnded: .alreadyEnded(id)
    case .alreadyCompleted: .alreadyCompleted(id)
    case .stillRunning: .stillRunning(id)
    case .uncompleted: .uncompleted(id)
    case .custodyHeld: .custodyHeld(id)
    case .unreadable: .unreadable(id, detail)
    case .unwritable: .unwritable(id, detail)
    }
  }
}
