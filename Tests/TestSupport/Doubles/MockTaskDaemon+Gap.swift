import CoworkRegistry

public extension MockTaskDaemon {
  /// What a worker can do between its reply's delivery and its task's note.
  enum Gap: Sendable {
    /// It asks its caller its next question.
    case asks(Question)
    /// It ends the turn and waits for a reply.
    case endsTurn(Int)
  }
}
