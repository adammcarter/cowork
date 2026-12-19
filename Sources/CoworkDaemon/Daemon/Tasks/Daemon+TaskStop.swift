import CoworkContract
import CoworkFailures
import CoworkRecords
import CoworkTransport

// @use-case:daemon.tasks.holding-a-task-stops-its-worker#stop
extension Daemon {
  /// Stops the worker a noted task watches. Holding the task id is enough
  /// (D6): a host that reconnected under a new label still holds it, so no
  /// session is compared here. A cancel by dispatch id keeps asking whether
  /// the session owns the work.
  func stopTask(_ task: String) async -> RegistryResult {
    guard let id = TaskID(task) else { return await say(DaemonRefusal.taskMalformedID) }
    let note: TaskNote
    do {
      guard let found = try await taskNotes.read(id) else {
        return await say(DaemonRefusal.taskUnknown, about: id)
      }
      note = found
    } catch {
      return await say(DaemonRefusal.taskUnreadable(error.detail ?? error.word.text), about: id)
    }
    if let ended = await endedRecord(note.dispatch) {
      return ended
    }
    guard await attachments.holding(note.dispatch) != nil else {
      return await say(DaemonRefusal.cancelNotLive, about: id)
    }
    return await stopHeld(note.dispatch)
  }
}

// @use-case:end daemon.tasks.holding-a-task-stops-its-worker#stop
