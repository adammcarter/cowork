import CoworkConfig

/// Frozen choices are reused for each process; only the task and resume handle change.
struct SessionInvocation: Sendable {
  let row: any CLIDescribing
  let request: InvocationRequest
  let spec: ProcessSpec
  let extraArguments: [String]

  func next(_ frame: ConversationFrame, continuation: String) throws -> ProcessSpec {
    let invocation = try InvocationBuilder().build(
      row,
      for: InvocationRequest(
        task: frame.message,
        model: request.model,
        effort: request.effort,
        workspace: request.workspace,
        resume: continuation,
        hasStandingText: request.hasStandingText,
        fallbackWorkingDirectory: request.fallbackWorkingDirectory,
      ),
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
