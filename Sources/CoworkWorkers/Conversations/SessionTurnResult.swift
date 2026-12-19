/// A driver's validated declaration for one numbered turn.
public struct SessionTurnResult: Equatable, Sendable {
  public let turn: Int
  public let succeeded: Bool
  public let answer: String

  public init(turn: Int, succeeded: Bool, answer: String = "") {
    self.turn = turn
    self.succeeded = succeeded
    self.answer = answer
  }
}
