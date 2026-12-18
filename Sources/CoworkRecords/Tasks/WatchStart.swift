/// Where a watch started: the question outstanding and the turn awaiting when
/// the task was made, so the question being answered or the turn being replied
/// to is not taken for what the task waits for. Zero passes over nothing.
public struct WatchStart: Equatable, Sendable, Codable {
  public let question: Int
  public let turn: Int

  public init(
    question: Int = 0,
    turn: Int = 0,
  ) {
    self.question = question
    self.turn = turn
  }
}
