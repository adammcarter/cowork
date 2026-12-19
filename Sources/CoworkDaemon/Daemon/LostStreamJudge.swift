import CoworkContract
import CoworkRecords
import CoworkWorkers

// @use-case:daemon.inheritance.process-birth-identity-gates-adoption#lost-keeps-its-stream
/// Reads a lost worker's kept stream through the shared judge, and keeps what
/// it found (the answer, its reasons) on an ending that stays lost: nobody saw
/// the process exit, so no stream can prove how it ended.
struct LostStreamJudge: KeptStreamJudging {
  private let judge: KeptStreamJudge

  init?(record: Record, secrets: Set<String>) {
    guard let judge = KeptStreamJudge(record: record, secrets: secrets) else { return nil }
    self.judge = judge
  }

  func judge(
    _ ending: Ending,
    of id: DispatchID,
    keptIn output: any OutputStoring,
  ) async -> KeptJudgement {
    let judged = await judge.judge(ending, of: id, keptIn: output)
    return KeptJudgement(
      ending: Ending(
        state: ending.state,
        at: ending.at,
        exitStatus: ending.exitStatus,
        reason: judged.ending.reason,
        answer: judged.ending.answer,
      ),
      continuation: judged.continuation,
      denials: judged.denials,
    )
  }
}

// @use-case:end daemon.inheritance.process-birth-identity-gates-adoption#lost-keeps-its-stream
