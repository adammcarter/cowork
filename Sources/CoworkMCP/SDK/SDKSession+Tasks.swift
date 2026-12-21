import CoworkToolKit
internal import MCP

// @use-case:tools.sdk-session.a-launch-runs-as-a-task#tasks
extension SDKSession {
  /// Tasks kept in the session's durable notes, polled every ten seconds and
  /// never expiring. `tasks/cancel` is answered by cowork itself: it is the
  /// only thing that stops the work a task watches.
  func serveTasks(on server: Server) async {
    let manager = TaskManager(
      store: DispatchTaskStore(notes: host),
      configuration: TaskManager.Configuration(
        defaultTimeToLive: nil,
        maximumTimeToLive: nil,
        pollInterval: DispatchTaskStore.pollInterval,
      ),
    )
    // @use-case:tools.sdk-session.a-task-change-is-pushed-to-its-listen-stream#pushed
    // Serving tasks through the SDK's manager is what pushes each change of a
    // task this process holds to the listen streams that name it.
    await server.serveTasks(with: manager)
    // @use-case:end tools.sdk-session.a-task-change-is-pushed-to-its-listen-stream#pushed
    await server.setHandler(for: CancelTask.self) { [host, statusLines] parameters, _ in
      try await Self.cancel(
        parameters.taskID,
        manager: manager,
        host: host,
        lines: statusLines,
      )
    }
  }

  /// A tool that runs as a task: what it started is watched under the task's
  /// id; a refusal is an ordinary answer and makes no task. The task's id goes
  /// out only once the watch has noted it, so a caller may name the task by
  /// its id the moment it holds it.
  func start(
    _ handler: any TaskAdmitting,
    arguments: [String: Value],
    context: Server.HandlerContext,
    server: Server,
  ) async -> CallTool.Result {
    let progress = CallProgress(context: context)
    await progress.begin()
    let admission = await handler.admit(arguments: .object(arguments.mapValues { JSON(value: $0) }))
    if !Task.isCancelled {
      await progress.end()
    }

    switch admission {
    case let .answered(result):
      return await said(host.withDirectives(result, tool: handler.name))
    case let .watching(started, addsTranscript, line, watch):
      // @use-case:tools.sdk-session.a-new-transcript-is-announced#announce
      if addsTranscript {
        await announceTranscriptsChanged(on: server)
      }
      // @use-case:end tools.sdk-session.a-new-transcript-is-announced#announce
      let host = host
      let (noting, noted) = AsyncStream.makeStream(of: Never.self)
      do {
        let created = try await context.runAsTask(
          pollInterval: DispatchTaskStore.pollInterval,
        ) { task in
          defer {
            noted.finish()
          }
          guard let id = task.taskID else {
            return await self.said(host.withDirectives(started, tool: handler.name))
          }
          let answer = await self.reporting(
            on: task,
            about: started.fields["id"].string,
            line: line,
          ) {
            await watch(id) {
              noted.finish()
            }
          }
          // @use-case:tools.sdk-session.an-ended-dispatch-answers-in-mcp-shape#cancelled-task
          switch await self.ending(answer, on: server) {
          case let .completed(rendered):
            return CallTool.Result(rendered: rendered)
          case let .cancelled(rendered):
            // A cancelled task carries no result: the answer is its status
            // message, and ending the work by cancellation is the SDK's one
            // way to end a task cancelled from inside it.
            await task.setStatusMessage(TaskEnding.statusMessage(rendered))
            throw CancellationError()
          }
          // @use-case:end tools.sdk-session.an-ended-dispatch-answers-in-mcp-shape#cancelled-task
        }
        // @use-case:tools.sdk-session.every-parent-tool-accepts-a-task-id#noted-before-the-id-goes-out
        for await _ in noting {}
        // @use-case:end tools.sdk-session.every-parent-tool-accepts-a-task-id#noted-before-the-id-goes-out
        return created
      } catch {
        // The work started but no task could be made for it: the caller is
        // told what started, as a plain call would have been.
        return await said(host.withDirectives(started, tool: handler.name))
      }
    }
  }

  /// How a watched task ends, once whatever the session noticed while
  /// composing its answer is said, and once a dispatch that ended has had
  /// its transcripts announced as changed.
  private func ending(_ answer: ToolResult, on server: Server) async -> TaskEnding {
    // @use-case:tools.sdk-session.a-transcript-is-announced-when-its-dispatch-ends#announce
    if let ended = host.endedTranscripts(answer) {
      await announceTranscriptsEnded(ended, on: server)
    }
    // @use-case:end tools.sdk-session.a-transcript-is-announced-when-its-dispatch-ends#announce
    let ending = await host.watched(answer)
    await reporter.announce(host.noticed())
    return ending
  }

  // @use-case:tools.sdk-session.only-tasks-cancel-stops-a-launch#one-door
  /// The one door that stops a task's work. The work is stopped first; a
  /// refusal leaves the task working and says why in closed words.
  private static func cancel(
    _ id: String,
    manager: TaskManager,
    host: any SessionHosting,
    lines: TaskStatusLines,
  ) async throws -> CancelTask.Result {
    guard let record = try await manager.record(id: id) else {
      throw MCPError.invalidParams("Unknown task")
    }
    guard !record.status.isTerminal else { return CancelTask.Result() }
    switch await host.stopWork(watchedBy: id) {
    case let .refused(words):
      throw MCPError.internalError(words)
    case .stopped:
      // @use-case:tools.sdk-session.a-working-task-names-its-step-and-dispatch#cancel-closes-the-line
      // The SDK keeps a cancelled task's status message: the working line is
      // closed first, so the task ends on the SDK's own word instead.
      await lines.close(id)
      // @use-case:end tools.sdk-session.a-working-task-names-its-step-and-dispatch#cancel-closes-the-line
      _ = try await manager.cancel(id: id)
      return CancelTask.Result()
    }
  }
  // @use-case:end tools.sdk-session.only-tasks-cancel-stops-a-launch#one-door
}

// @use-case:end tools.sdk-session.a-launch-runs-as-a-task#tasks
