import CoworkToolKit

/// What a host task is, read from the host's own durable note of it, and the
/// one door that stops the work a task watches.
///
/// Every answer is in the session's own terms. A task this process never saw
/// (a session restarted, a daemon restarted) is read from the note, so a
/// client polling a task it holds still learns what became of it.
package protocol TaskWatching: Sendable {
  /// Where the task stands now.
  func watchedTask(_ id: String) async -> WatchedTask
  /// Stops the work the task watches and writes the task down as cancelled.
  /// Only a client's `tasks/cancel` reaches this.
  func stopWork(watchedBy id: String) async -> WorkStop
  /// A watch's answer as a caller reads it: the session's banner, and none of
  /// the follow-up directives a plain answer carries, since the task is the
  /// follow-up; and how the task ends with it, cancelled when the worker was.
  func watched(_ result: ToolResult) async -> TaskEnding
}
