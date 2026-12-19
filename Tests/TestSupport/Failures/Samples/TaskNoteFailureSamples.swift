import CoworkContract
import CoworkFailures

/// Every case of TaskNoteFailure, built with a detail.
public enum TaskNoteFailureSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case alreadyNoted, unknown, alreadyEnded, notAnEnding, unwritable, unreadable
  }

  public static func kind(of failure: TaskNoteFailure) -> Kind {
    switch failure {
    case .alreadyNoted: .alreadyNoted
    case .unknown: .unknown
    case .alreadyEnded: .alreadyEnded
    case .notAnEnding: .notAnEnding
    case .unwritable: .unwritable
    case .unreadable: .unreadable
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> TaskNoteFailure {
    switch kind {
    case .alreadyNoted: .alreadyNoted(SampleSubjects.note)
    case .unknown: .unknown(SampleSubjects.task)
    case .alreadyEnded: .alreadyEnded(SampleSubjects.note)
    case .notAnEnding: .notAnEnding(SampleSubjects.task)
    case .unwritable: .unwritable(SampleSubjects.task, detail)
    case .unreadable: .unreadable(SampleSubjects.task, detail)
    }
  }
}
