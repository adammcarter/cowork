import CoworkContract

/// Names the dispatch a task watches, from the task's note.
protocol TaskResolving: Sendable {
  func dispatch(watchedBy task: TaskID) async -> TaskResolution
}
