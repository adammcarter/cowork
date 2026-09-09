import CoworkConfig
import Foundation

extension Launcher {
  func sessionDriver(
    _ row: any CLIDescribing,
    request: LaunchRequest,
    plan: LaunchPlan,
  ) -> (any SessionDriving)? {
    guard request.conversation != nil else { return nil }
    if let journal = plan.journal {
      return JournalSessionDriver(journal: journal)
    }
    if row.session?.protocolName == .acp || row.session?.driver == "acp" {
      return ACPSessionDriver(
        task: request.invocation.task,
        cwd: request.invocation.workspace ?? plan.spec
          .workingDirectory ?? FileManager.default.currentDirectoryPath,
      )
    }
    guard row.session?.driver == "resume-per-turn" else { return RetainedSessionDriver() }
    let invocation = SessionInvocation(
      row: row,
      request: request.invocationForLaunch,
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
