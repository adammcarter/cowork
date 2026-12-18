/// Which watch a task is: what the host asked for when it was made.
public enum TaskWatch: String, Sendable, Codable, CaseIterable {
  /// A worker was started and the task watches it to its end.
  case launch
  /// A conversation was resumed.
  case resume
  /// A question was answered and the task watches for what comes next.
  case reply
  /// An existing dispatch is watched.
  case wait
}
