import CoworkConfig
import CoworkWorkers

struct SessionStamp {
  let hello: SessionHello

  /// What the session SAID, over anything the request states for itself. A
  /// session cannot file work under another session's name, and the daemon's
  /// own process never appears on a record.
  func request(_ request: LaunchRequest) -> LaunchRequest {
    LaunchRequest(
      id: request.id,
      intent: request.intent,
      origin: hello.origin,
      invocation: placed(request.invocation),
      provider: request.provider,
      toolServers: request.toolServers,
      standingText: request.standingText,
      workspaceProvisioned: request.workspaceProvisioned,
      conversation: request.conversation,
    )
  }

  /// A worker whose ask names no workspace runs where the SESSION is, never
  /// where the daemon is: the daemon left the directory it was started in, and
  /// a worker inheriting that would run at the root of the disk.
  private func placed(
    _ invocation: InvocationRequest,
  ) -> InvocationRequest {
    guard invocation.workspace == nil else { return invocation }
    return InvocationRequest(
      task: invocation.task,
      model: invocation.model,
      effort: invocation.effort,
      workspace: hello.workingDirectory,
      resume: invocation.resume,
      hasStandingText: invocation.hasStandingText,
    )
  }
}
