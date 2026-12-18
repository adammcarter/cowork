import CoworkRecords
import CoworkTransport

// @use-case:daemon.tasks.holding-a-task-stops-its-worker#stop
extension Daemon {
  /// Stops the worker a noted task watches. Holding the task id is enough
  /// (D6): a host that reconnected under a new label still holds it, so no
  /// session is compared here. A cancel by dispatch id keeps asking whether
  /// the session owns the work.
  func stopTask(_ task: String) async -> RegistryResult {
    guard let id = TaskID(task) else { return .unavailable("task.malformed_id") }
    let note: TaskNote
    do {
      guard let found = try await taskNotes.read(id) else { return .unavailable("task.unknown") }
      note = found
    } catch {
      return .unavailable("task.unreadable")
    }
    if let ended = await endedRecord(note.dispatch) {
      return ended
    }
    guard await attachments.holding(note.dispatch) != nil else {
      return .unavailable("cancel.not_live: no live worker for this task")
    }
    return await stopHeld(note.dispatch)
  }
}

// @use-case:end daemon.tasks.holding-a-task-stops-its-worker#stop
