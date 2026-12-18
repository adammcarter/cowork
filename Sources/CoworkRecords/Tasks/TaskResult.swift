/// What a task came to, once it came to something.
public enum TaskResult: Equatable, Sendable, Codable {
  /// The dispatch ended and its settlement was discharged.
  case ended(Ending)
  /// The worker stopped to ask its caller something after the watch began.
  case askedItsCaller(number: Int, text: String)
  /// A conversation finished a turn after the watch began and is waiting.
  case awaitingInput(turn: Int)
  /// The dispatch the note names is not on record.
  case noSuchDispatch(DispatchID)
  /// The dispatch ended but its settlement failed and is still failing.
  case settlementFault(String)
  /// The dispatch's record could not be read.
  case recordUnreadable(String)
}
