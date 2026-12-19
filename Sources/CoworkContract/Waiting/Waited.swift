/// WHY A TASK'S WAIT CAME BACK, which is a different question from what the
/// record says.
///
/// A live dispatch at the end of a task may have stopped to ask its caller
/// something, or finished a turn and be waiting for a reply — the same state,
/// different things learned. Only the task knows which, so it says which.
public enum Waited: Codable, Equatable, Sendable {
  /// It ended, and this is the ending the ledger holds.
  case ended(Ending)
  /// The worker stopped to ask its caller something. It is still running — it
  /// holds its process and its context — so nothing about the record would say
  /// so, and a wait that slept on it would be the deadlock with one extra step.
  case askedItsCaller(Question)
  /// A completed interactive turn is ready for a reply using this turn id.
  case awaitingInput(turn: Int)
}
