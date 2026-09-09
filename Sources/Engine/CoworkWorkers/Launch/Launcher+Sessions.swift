import CoworkConfig

extension Launcher {
  func sessionDriver(
    _ row: any CLIDescribing,
    request: LaunchRequest,
    plan: LaunchPlan,
  ) -> (any SessionDriving)? {
    guard request.conversation != nil else { return nil }
    guard row.session?.driver == "resume-per-turn" else { return RetainedSessionDriver() }
    let invocation = SessionInvocation(
      row: row,
      request: InvocationRequest(
        task: request.invocation.task,
        model: request.invocation.model,
        effort: request.invocation.effort,
        workspace: request.invocation.workspace,
        resume: request.invocation.resume,
        hasStandingText: request.standingText != nil,
        fallbackWorkingDirectory: request.invocation.fallbackWorkingDirectory,
      ),
      spec: plan.spec,
      extraArguments: plan.extraArguments,
    )
    return ProcessPerTurnDriver { frame, continuation in
      let process = try await spawner.spawn(invocation.next(frame, continuation: continuation))
      do {
        try await records.recordProcess(
          process.pid,
          startedAt: identifying.startTime(of: process.pid),
          for: request.id,
        )
      } catch {
        await process.stop(gracePeriod: .zero)
        throw error
      }
      return process
    }
  }
}
