import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#conversation-failure-word
extension ConversationFailure: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .declarationConflict: .refused("declarationConflict")
    case .unknown: .refused("unknown")
    case .ended: .refused("ended")
    case let .storage(inner): inner.word
    case .pendingQuestion: .refused("pendingQuestion")
    case .wrongQuestion: .refused("wrongQuestion")
    case .notAsking: .refused("notAsking")
    case .wrongTurn: .refused("wrongTurn")
    case .notAwaiting: .refused("notAwaiting")
    case .notConversation: .refused("notConversation")
    case .alreadyStarted: .refused("alreadyStarted")
    case .driverLost: .refused("driverLost")
    case .invalidInput: .refused("invalidInput")
    case .capacity: .refused("capacity")
    case .transferFailed: .refused("transferFailed")
    case .predecessorRunning: .refused("predecessorRunning")
    case .noContinuation: .refused("noContinuation")
    case .launchRefused: .refused("launchRefused")
    case .unprovenInheritance: .refused("unprovenInheritance")
    case .predecessorTornDown: .refused("predecessorTornDown")
    case .backendChanged: .refused("backendChanged")
    case .sameDispatch: .refused("sameDispatch")
    }
  }

  public var subject: String? {
    switch self {
    case let .storage(inner): inner.subject
    case let .backendChanged(transition, _): transition.predecessor.value
    default: nil
    }
  }

  public var detail: String? {
    switch self {
    case let .ended(state): "ended \(state.rawValue)"
    case let .storage(inner): inner.detail
    case let .backendChanged(transition, moved):
      ([transition.description] + moved.map(\.description)).joined(separator: "; ")
    default: nil
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#conversation-failure-word
