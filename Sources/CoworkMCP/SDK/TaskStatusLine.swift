// @use-case:tools.sdk-session.a-working-task-names-its-step-and-dispatch#status-line
/// One working task's status message: the readable line naming its step and
/// dispatch, then the latest event about that dispatch, kept to one short line
/// so a /tasks row can show it whole.
///
/// Once closed it says nothing more: a task that ended, or one a client is
/// cancelling, must not be handed its working line again.
actor TaskStatusLine {
  /// The longest status message a task carries, event included.
  static let bound = 72
  static let separator = " · "

  private let line: String
  private let show: @Sendable (String?) async -> Void
  private var isClosed = false

  init(
    _ line: String,
    show: @escaping @Sendable (String?) async -> Void,
  ) {
    self.line = line
    self.show = show
  }

  /// Shows the readable line alone.
  func begin() async {
    guard !isClosed else { return }
    await show(Self.bounded(line))
  }

  /// Shows the readable line with `event` after it, in place of any earlier one.
  func say(_ event: String) async {
    guard !isClosed else { return }
    await show(Self.bounded(line + Self.separator + event))
  }

  /// Clears the status message, once, and says nothing after.
  func close() async {
    guard !isClosed else { return }
    isClosed = true
    await show(nil)
  }

  static func bounded(_ text: String) -> String {
    let single = text.split(whereSeparator: \.isNewline).joined(separator: " ")
    guard single.count > bound else { return single }
    return String(single.prefix(bound - 1)) + "…"
  }
}

// @use-case:end tools.sdk-session.a-working-task-names-its-step-and-dispatch#status-line
