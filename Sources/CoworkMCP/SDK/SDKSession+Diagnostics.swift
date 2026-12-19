import CoworkToolKit
internal import MCP

// @use-case:tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#while-watching
extension SDKSession {
  /// How often a watching task asks the diagnostics what is new.
  static let diagnosticLap: Duration = .seconds(2)

  /// Runs `watch` while the session says what it notices: once as the watch
  /// begins, every `diagnosticLap` while it runs, and once more as it ends,
  /// before the task completes. Events about `dispatch` go on the task's
  /// status line as well. MCP logging is not used: at 2026-07-28 it is
  /// deprecated, and this session does not offer it.
  nonisolated func reporting(
    on task: TaskContext,
    about dispatch: String?,
    line: String,
    _ watch: @Sendable () async -> ToolResult,
  ) async -> ToolResult {
    let reporter = reporter
    let clock = clock
    // @use-case:tools.sdk-session.a-working-task-names-its-step-and-dispatch#begin
    // The readable line goes up before anything is watched, so no event can
    // land first and be overwritten, and before the task's id goes out.
    let status = TaskStatusLine(line) { message in
      await task.setStatusMessage(message)
    }
    await status.begin()
    if let id = task.taskID {
      await statusLines.keep(status, for: id)
    }
    // @use-case:end tools.sdk-session.a-working-task-names-its-step-and-dispatch#begin
    var watcher: Int?
    if let dispatch {
      watcher = await reporter.watch(dispatch: dispatch) { event in
        await status.say(event)
      }
    }
    // The watch starts at once, beside the first report: the task's note is
    // written as the watch begins, and a caller may address the task by its
    // id the moment it holds it.
    let ticker = Task {
      while !Task.isCancelled {
        await reporter.report()
        do {
          try await clock.sleep(for: Self.diagnosticLap)
        } catch {
          return
        }
      }
    }
    let answer = await watch()
    ticker.cancel()

    await reporter.report()
    if let watcher {
      await reporter.unwatch(watcher)
    }
    // The line said what was happening; once the watch is over nothing is,
    // and a finished task must show neither its step nor its last event as if
    // they were news.
    await status.close()
    if let id = task.taskID {
      await statusLines.close(id)
    }
    return answer
  }
}

// @use-case:end tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#while-watching
