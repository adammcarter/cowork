import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#conversation-failure-word
extension ConversationFailure: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .declarationConflict: .refused("conversation.declaration_conflict")
    case .unknown: .refused("unknown")
    case .ended: .refused("ended")
    case let .storage(inner): inner.word
    case .pendingQuestion: .refused("conversation.pending_question")
    case .wrongQuestion: .refused("conversation.wrong_question")
    case .notAsking: .refused("conversation.not_asking")
    case .wrongTurn: .refused("conversation.wrong_turn")
    case .notAwaiting: .refused("conversation.not_awaiting")
    case .notConversation: .refused("conversation.not_conversation")
    case .alreadyStarted: .refused("conversation.already_started")
    case .driverLost: .refused("conversation.driver_lost")
    case .invalidInput: .refused("conversation.invalid_input")
    case .capacity: .refused("capacity")
    case .transferFailed: .refused("conversation.transfer_failed")
    case .predecessorRunning: .refused("conversation.predecessor_running")
    case .noContinuation: .refused("conversation.no_continuation")
    case .launchRefused: .refused("launch.refused")
    case .unprovenInheritance: .refused("conversation.unproven_inheritance")
    case .predecessorTornDown: .refused("conversation.predecessor_torn_down")
    case .backendChanged: .refused("conversation.backend_changed")
    case .sameDispatch: .refused("conversation.same_dispatch")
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
