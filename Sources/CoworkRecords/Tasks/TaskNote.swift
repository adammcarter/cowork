import Foundation

/// The durable note of one host task: which dispatch it watches, which watch it
/// is, where the watch started and, once it has one, how it ended. Written so a
/// daemon that restarts can still say what became of a task a host is polling.
public struct TaskNote: Equatable, Sendable, Codable {
  public let task: TaskID
  public let dispatch: DispatchID
  public let watch: TaskWatch
  public let start: WatchStart
  /// The session the note was made for, as its work is filed.
  public let session: String
  public let createdAt: Date
  public var progress: TaskProgress

  public init(
    task: TaskID,
    dispatch: DispatchID,
    watch: TaskWatch,
    start: WatchStart = WatchStart(),
    session: String,
    createdAt: Date,
    progress: TaskProgress = .working,
  ) {
    self.task = task
    self.dispatch = dispatch
    self.watch = watch
    self.start = start
    self.session = session
    self.createdAt = createdAt
    self.progress = progress
  }

  /// The note with its ending. The same ending again is no change; another one,
  /// or a return to working, is refused.
  public func settled(as progress: TaskProgress) throws(TaskNoteFailure) -> TaskNote {
    guard progress.isTerminal else { throw .notAnEnding(task) }
    guard self.progress.isTerminal else {
      var settled = self
      settled.progress = progress
      return settled
    }
    guard self.progress == progress else { throw .alreadyEnded(self) }
    return self
  }
}
