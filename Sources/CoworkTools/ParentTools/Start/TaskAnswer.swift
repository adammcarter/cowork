import CoworkDaemon
import CoworkFailures
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTransport

// @use-case:tools.sdk-session.a-launch-runs-as-a-task#answer
/// What a task says once it came to something: the dispatch's report with the
/// reason the watch ended, without the `next` follow-up that tells a caller
/// holding no task how to look again, since the task did the watching.
enum TaskAnswer {
  static let followUps = ["next"]

  /// The answer for a note that ended; nil while it is still working.
  static func answer(_ note: TaskNote, daemon: any DaemonCalling) async throws -> ToolResult? {
    switch note.progress {
    case .working:
      nil
    case .cancelled:
      ToolResult(message: "task.cancelled")
    case let .failed(reason):
      ToolResult(failure: "fault", message: reason)
    case let .completed(result):
      try await answer(result, dispatch: note.dispatch, daemon: daemon)
    }
  }

  /// The daemon could not be reached while watching: the watch on this
  /// dispatch ended, and the dispatch was not stopped.
  static func lost(_ dispatch: DispatchID) -> ToolResult {
    ToolResult(said: SessionFailure.daemonLost(dispatch).said)
  }

  /// The daemon could not be reached to read this task's note.
  static func unreachable(_ task: String) -> ToolResult {
    ToolResult(said: SessionFailure.daemonUnreachable.about(task).said)
  }

  private static func answer(
    _ result: TaskResult,
    dispatch: DispatchID,
    daemon: any DaemonCalling,
  ) async throws -> ToolResult {
    let waited: Waited
    switch result {
    case let .ended(ending): waited = .ended(ending)
    case let .askedItsCaller(number, text): waited = .askedItsCaller(Question(
        number: number,
        text: text,
      ))
    case let .awaitingInput(turn): waited = .awaitingInput(turn: turn)
    case .noSuchDispatch: return ToolResult(said: LedgerFailure.notFound(dispatch).said)
    case let .settlementFault(said), let .recordUnreadable(said): return ToolResult(said: said)
    }
    let report = try await DispatchReport(daemon: daemon).answer(id: dispatch, wait: waited)
    return withoutFollowUps(report)
  }

  private static func withoutFollowUps(_ result: ToolResult) -> ToolResult {
    guard var fields = result.fields.object else { return result }
    for key in followUps {
      fields[key] = nil
    }
    return ToolResult(
      fields: .object(fields),
      payloadKey: result.payloadKey,
      payload: result.payload,
    )
  }
}

// @use-case:end tools.sdk-session.a-launch-runs-as-a-task#answer
