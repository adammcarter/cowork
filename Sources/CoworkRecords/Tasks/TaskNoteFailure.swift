/// Why a task note could not be made, read or ended.
public enum TaskNoteFailure: Error, Equatable, Sendable {
  /// A note for this task already names another dispatch or watch.
  case alreadyNoted(TaskNote)
  /// No note for this task.
  case unknown(TaskID)
  /// The note already ended, another way.
  case alreadyEnded(TaskNote)
  /// Working is not an ending.
  case notAnEnding(TaskID)
  case unwritable(TaskID, String)
  case unreadable(TaskID, String)
}
