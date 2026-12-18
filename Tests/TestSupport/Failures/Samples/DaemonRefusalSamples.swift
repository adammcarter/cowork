import CoworkDaemon
import CoworkFailures

/// Every case of DaemonRefusal, built with a detail.
///
/// Both switches are getters, as the type's own `word` is: a function with a
/// case per line counts every case against its complexity, and the switch has
/// to name every case for the compiler to hold the walk complete.
public enum DaemonRefusalSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case cancelNotOwned, cancelNotLive, taskMalformedID, taskNoSuchDispatch, taskUnknown,
         taskUnreadable, launchRefused, cursorInvalid, answerTooLarge, backendUnavailable,
         invalidSelection, requestMalformed, stopping, retiring, alreadyHeld, retireInUse
  }

  /// One case built with a detail.
  struct Built {
    let kind: Kind
    let detail: String

    var failure: DaemonRefusal {
      switch kind {
      case .cancelNotOwned: .cancelNotOwned
      case .cancelNotLive: .cancelNotLive
      case .taskMalformedID: .taskMalformedID
      case .taskNoSuchDispatch: .taskNoSuchDispatch
      case .taskUnknown: .taskUnknown
      case .taskUnreadable: .taskUnreadable(detail)
      case .launchRefused: .launchRefused
      case .cursorInvalid: .cursorInvalid(detail)
      case .answerTooLarge: .answerTooLarge
      case .backendUnavailable: .backendUnavailable
      case .invalidSelection: .invalidSelection
      case .requestMalformed: .requestMalformed(detail)
      case .stopping: .stopping
      case .retiring: .retiring(detail)
      case .alreadyHeld: .alreadyHeld(SampleSubjects.dispatch)
      case .retireInUse: .retireInUse
      }
    }
  }

  public static func kind(of failure: DaemonRefusal) -> Kind {
    failure.sampleKind
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> DaemonRefusal {
    Built(kind: kind, detail: detail).failure
  }
}

private extension DaemonRefusal {
  var sampleKind: DaemonRefusalSamples.Kind {
    switch self {
    case .cancelNotOwned: .cancelNotOwned
    case .cancelNotLive: .cancelNotLive
    case .taskMalformedID: .taskMalformedID
    case .taskNoSuchDispatch: .taskNoSuchDispatch
    case .taskUnknown: .taskUnknown
    case .taskUnreadable: .taskUnreadable
    case .launchRefused: .launchRefused
    case .cursorInvalid: .cursorInvalid
    case .answerTooLarge: .answerTooLarge
    case .backendUnavailable: .backendUnavailable
    case .invalidSelection: .invalidSelection
    case .requestMalformed: .requestMalformed
    case .stopping: .stopping
    case .retiring: .retiring
    case .alreadyHeld: .alreadyHeld
    case .retireInUse: .retireInUse
    }
  }
}
