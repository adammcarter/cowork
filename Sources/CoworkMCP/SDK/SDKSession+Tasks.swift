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
    await server.serveTasks(with: manager)
    await server.setHandler(for: CancelTask.self) { [host] parameters, _ in
      try await Self.cancel(parameters.taskID, manager: manager, host: host)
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
      return await CallTool.Result(rendered: host.withDirectives(result, tool: handler.name))
    case let .watching(started, addsTranscript, watch):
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
            return await CallTool.Result(rendered: host.withDirectives(started, tool: handler.name))
          }
          let answer = await self.reporting(on: task, about: started.fields["id"].string) {
            await watch(id) {
              noted.finish()
            }
          }
          return await CallTool.Result(rendered: host.watched(answer))
        }
        // @use-case:tools.sdk-session.every-parent-tool-accepts-a-task-id#noted-before-the-id-goes-out
        for await _ in noting {}
        // @use-case:end tools.sdk-session.every-parent-tool-accepts-a-task-id#noted-before-the-id-goes-out
        return created
      } catch {
        // The work started but no task could be made for it: the caller is
        // told what started, as a plain call would have been.
        return await CallTool.Result(rendered: host.withDirectives(started, tool: handler.name))
      }
    }
  }

  // @use-case:tools.sdk-session.only-tasks-cancel-stops-a-launch#one-door
  /// The one door that stops a task's work. The work is stopped first; a
  /// refusal leaves the task working and says why in closed words.
  private static func cancel(
    _ id: String,
    manager: TaskManager,
    host: any SessionHosting,
  ) async throws -> CancelTask.Result {
    guard let record = try await manager.record(id: id) else {
      throw MCPError.invalidParams("Unknown task")
    }
    guard !record.status.isTerminal else { return CancelTask.Result() }
    switch await host.stopWork(watchedBy: id) {
    case let .refused(words):
      throw MCPError.internalError(words)
    case .stopped:
      _ = try await manager.cancel(id: id)
      return CancelTask.Result()
    }
  }
  // @use-case:end tools.sdk-session.only-tasks-cancel-stops-a-launch#one-door
}

// @use-case:end tools.sdk-session.a-launch-runs-as-a-task#tasks
