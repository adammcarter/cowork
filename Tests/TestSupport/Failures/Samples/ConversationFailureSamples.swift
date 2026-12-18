import CoworkFailures
import CoworkFiles
import CoworkRecords

/// Every case of ConversationFailure, built with a detail.
///
/// Both switches are getters, as the type's own `word` is: a function with a
/// case per line counts every case against its complexity, and the switch has
/// to name every case for the compiler to hold the walk complete.
public enum ConversationFailureSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case declarationConflict, unknown, ended, storage, pendingQuestion, wrongQuestion, notAsking,
         wrongTurn, notAwaiting, notConversation, alreadyStarted, driverLost, invalidInput,
         capacity,
         transferFailed, predecessorRunning, noContinuation, launchRefused, unprovenInheritance,
         predecessorTornDown, backendChanged, sameDispatch
  }

  /// One case built with a detail.
  struct Built {
    let kind: Kind
    let detail: String

    var failure: ConversationFailure {
      switch kind {
      case .declarationConflict: .declarationConflict
      case .unknown: .unknown
      case .ended: .ended(.failed)
      case .storage: .storage(.unreadable(SampleSubjects.dispatch, detail))
      case .pendingQuestion: .pendingQuestion
      case .wrongQuestion: .wrongQuestion
      case .notAsking: .notAsking
      case .wrongTurn: .wrongTurn
      case .notAwaiting: .notAwaiting
      case .notConversation: .notConversation
      case .alreadyStarted: .alreadyStarted
      case .driverLost: .driverLost
      case .invalidInput: .invalidInput
      case .capacity: .capacity
      case .transferFailed: .transferFailed
      case .predecessorRunning: .predecessorRunning
      case .noContinuation: .noContinuation
      case .launchRefused: .launchRefused
      case .unprovenInheritance: .unprovenInheritance
      case .predecessorTornDown: .predecessorTornDown
      case .backendChanged: .backendChanged(
          BackendTransition(
            predecessor: SampleSubjects.dispatch,
            predecessorFingerprint: "before",
            currentFingerprint: "after",
          ),
          [BackendDifference(field: "model", before: "small", after: detail)],
        )
      case .sameDispatch: .sameDispatch
      }
    }
  }

  public static func kind(of failure: ConversationFailure) -> Kind {
    failure.sampleKind
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> ConversationFailure {
    Built(kind: kind, detail: detail).failure
  }
}

private extension ConversationFailure {
  var sampleKind: ConversationFailureSamples.Kind {
    switch self {
    case .declarationConflict: .declarationConflict
    case .unknown: .unknown
    case .ended: .ended
    case .storage: .storage
    case .pendingQuestion: .pendingQuestion
    case .wrongQuestion: .wrongQuestion
    case .notAsking: .notAsking
    case .wrongTurn: .wrongTurn
    case .notAwaiting: .notAwaiting
    case .notConversation: .notConversation
    case .alreadyStarted: .alreadyStarted
    case .driverLost: .driverLost
    case .invalidInput: .invalidInput
    case .capacity: .capacity
    case .transferFailed: .transferFailed
    case .predecessorRunning: .predecessorRunning
    case .noContinuation: .noContinuation
    case .launchRefused: .launchRefused
    case .unprovenInheritance: .unprovenInheritance
    case .predecessorTornDown: .predecessorTornDown
    case .backendChanged: .backendChanged
    case .sameDispatch: .sameDispatch
    }
  }
}
