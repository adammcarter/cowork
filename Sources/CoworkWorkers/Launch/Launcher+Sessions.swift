import CoworkConfig
import CoworkContract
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
    if speaksACP(row) {
      // @use-case:workers.launch.the-denial-rule-precedes-every-workers-prose#acp-first-prompt
      // The first prompt is the task as this row is handed it, which on a row
      // with no carrier has cowork's denial rule in front, never the caller's
      // brief as the record keeps it.
      return ACPSessionDriver(
        task: plan.invocation.task,
        cwd: request.invocation.workspace ?? plan.spec
          .workingDirectory ?? FileManager.default.currentDirectoryPath,
        servers: plan.toolServers,
      )
      // @use-case:end workers.launch.the-denial-rule-precedes-every-workers-prose#acp-first-prompt
    }
    guard row.session?.driver == "resume-per-turn" else { return RetainedSessionDriver() }
    let invocation = SessionInvocation(
      row: row,
      request: plan.invocation,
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
