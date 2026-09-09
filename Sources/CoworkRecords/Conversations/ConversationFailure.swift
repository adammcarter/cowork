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
  case backendChanged(BackendTransition)
  case sameDispatch
}
