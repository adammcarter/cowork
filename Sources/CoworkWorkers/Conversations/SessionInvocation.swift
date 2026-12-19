import CoworkConfig
import CoworkContract

/// Frozen choices are reused for each process; only the task and resume handle change.
struct SessionInvocation: Sendable {
  let row: any CLIDescribing
  let request: InvocationRequest
  let spec: ProcessSpec
  let extraArguments: [String]

  func requestForTurn(_ frame: ConversationFrame, continuation: String) -> InvocationRequest {
    request.updating {
      $0.task = frame.message
      $0.resume = continuation
    }
  }

  func next(_ frame: ConversationFrame, continuation: String) throws -> ProcessSpec {
    let invocation = try InvocationBuilder().build(
      row,
      for: requestForTurn(frame, continuation: continuation),
      session: row.session,
    )
    return ProcessSpec(
      executable: invocation.executable,
      arguments: invocation.arguments + extraArguments + invocation.continuationArguments,
      environment: spec.environment,
      workingDirectory: invocation.workingDirectory,
      stdin: StdinShaper().shape(frame.message, as: row.taskDelivery),
    )
  }
}
