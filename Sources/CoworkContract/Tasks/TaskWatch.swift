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

  // @use-case:tools.sdk-session.a-new-transcript-is-announced#starts-dispatch
  /// Whether the work watched is a dispatch that did not exist before: a
  /// launch or a resume makes one; a reply or a wait watches one already there.
  public var startsDispatch: Bool {
    switch self {
    case .launch, .resume: true
    case .reply, .wait: false
    }
  }
  // @use-case:end tools.sdk-session.a-new-transcript-is-announced#starts-dispatch
}
