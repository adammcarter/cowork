import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

struct StartHandler: TaskAdmitting {
  let context: WriteContext
  let name = "dispatch_start"
  var schema: JSON {
    StartSchema.value
  }

  func call(arguments: JSON) async -> ToolResult {
    await context.perform(arguments, schema: schema) { arguments in
      try await StartAnswer.call(arguments, context: context)
    }
  }

  // @use-case:tools.sdk-session.a-launch-runs-as-a-task#admit
  /// The launch is the call; what it started is watched as a task. A refusal
  /// starts nothing and is answered as a plain call answers it.
  func admit(arguments: JSON) async -> TaskAdmission {
    let launched: (answer: ToolResult, started: DispatchID?)
    do {
      launched = try await StartAnswer.launch(
        ReadArguments(arguments, schema: schema),
        context: context,
      )
    } catch let failure as ToolFailure {
      return .answered(failure.result)
    } catch {
      return .answered(ToolResult(failure: "fault", message: "Daemon call failed or was cancelled"))
    }
    guard let dispatch = launched.started else { return .answered(launched.answer) }
    let watch = LaunchWatch(daemon: context.daemon, clock: context.clock)
    return .watching(started: launched.answer) { task in
      await watch.watch(task: task, dispatch: dispatch)
    }
  }
  // @use-case:end tools.sdk-session.a-launch-runs-as-a-task#admit
}
