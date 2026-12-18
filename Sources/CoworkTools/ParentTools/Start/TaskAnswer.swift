import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTransport

// @use-case:tools.sdk-session.a-launch-runs-as-a-task#answer
/// What a task says once it came to something: the answer `dispatch_wait`
/// gives for the same thing, without the follow-ups that tell a caller how to
/// keep watching, since the task did the watching.
enum TaskAnswer {
  static let followUps = ["next", "monitor", "monitor-bound", "monitor-session"]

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

  /// The daemon could not be reached while watching. The dispatch was not
  /// stopped, and the answer says so.
  static func lost(_ dispatch: DispatchID) -> ToolResult {
    ToolResult(
      failure: "fault",
      message: "daemon.lost: the watch on \(dispatch.value) ended; the dispatch was not stopped",
    )
  }

  /// The daemon could not be reached to read a task's note.
  static let unreachable = ToolResult(
    failure: "fault",
    message: "daemon.unreachable: the task's note could not be read; ask again",
  )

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
    case .noSuchDispatch: return ToolResult(message: "no such dispatch")
    case let .settlementFault(fault): return ToolResult(failure: "fault", message: fault)
    case let .recordUnreadable(failure): return ToolResult(failure: "fault", message: failure)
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
