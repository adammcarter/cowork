// @use-case:tools.sdk-session.a-working-task-names-its-step-and-dispatch#status-lines
/// The status lines of the tasks this session is watching, by task id, so the
/// `tasks/cancel` handler can close a task's working line before the SDK
/// ends the task with it.
actor TaskStatusLines {
  private var open: [String: TaskStatusLine] = [:]

  func keep(_ line: TaskStatusLine, for task: String) {
    open[task] = line
  }

  /// Closes the task's line, if this session holds one, and forgets it.
  func close(_ task: String) async {
    let line = open.removeValue(forKey: task)
    await line?.close()
  }
}

// @use-case:end tools.sdk-session.a-working-task-names-its-step-and-dispatch#status-lines
