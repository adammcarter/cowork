/// What came of stopping the work a task watches.
package enum WorkStop: Sendable, Equatable {
  /// The work was stopped and the task written down as cancelled.
  case stopped
  /// Nothing was stopped, in closed words; the task goes on.
  case refused(String)
}
