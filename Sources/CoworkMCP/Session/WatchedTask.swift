import CoworkToolKit
import Foundation

/// A host task as the session's note of it reads.
package enum WatchedTask: Sendable, Equatable {
  /// Not a task id at all, so no task by that name.
  case none
  /// Still watching, since the note was made.
  case working(since: Date)
  /// A client cancelled it.
  case cancelled(since: Date)
  /// It came to something: this rendered answer. A refusal of the note itself
  /// (unknown, unreadable) also ends here, as an error answer, so a client is
  /// never left polling a task forever.
  case ended(JSON, since: Date)
  /// Its worker was cancelled: the task ends cancelled, told this rendered
  /// answer as its status message.
  case stopped(JSON, since: Date)
  /// The note could not be reached. An error answer that is not kept: the next
  /// poll asks again.
  case unreachable(JSON)
}
