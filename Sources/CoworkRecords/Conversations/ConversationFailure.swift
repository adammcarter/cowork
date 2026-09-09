import CoworkFiles

public enum ConversationFailure: Error, Codable, Equatable, Sendable {
  case declarationConflict
  case unknown
  case ended(DispatchState)
  case storage(RecordStoreFailure)
  case pendingQuestion
  case wrongQuestion
  case notAsking
  case wrongTurn
  case notAwaiting
  case notConversation
  case alreadyStarted
  case driverLost
  case invalidInput
  case capacity
  case transferFailed
  case predecessorRunning
  case noContinuation
  case launchRefused
  case unprovenInheritance
  case predecessorTornDown
  /// The transition an acknowledgement must name, and every field that moved
  /// with both ends of each — a refusal is a question the agent can put to
  /// its user, and half a question sends them looking for the rest.
  case backendChanged(BackendTransition, [BackendDifference])
  case sameDispatch
}
