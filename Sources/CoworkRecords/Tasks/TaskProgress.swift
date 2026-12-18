/// Where a task stands. Every case but `working` is an ending, and an ending
/// is written once: a task never goes back to working.
public enum TaskProgress: Equatable, Sendable, Codable {
  case working
  case completed(TaskResult)
  /// Only the host's own cancel of the task says this.
  case cancelled
  case failed(String)

  public var isTerminal: Bool {
    self != .working
  }
}
