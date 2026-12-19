import CoworkContract
import CoworkRecords

/// Judges a worker's ending from the stdout cowork KEPT rather than captured.
///
/// A detached worker writes its stream straight to the kept file, and a worker a
/// successor adopted wrote it for a daemon that is gone: in both, no capture saw
/// the bytes while they arrived. Settlement asks this before the ending is
/// written, so the row's output rule still finds the answer, the declared
/// verdict and the continuation, and the record reads as an attached one would.
package protocol KeptStreamJudging: Sendable {
  func judge(
    _ ending: Ending,
    of id: DispatchID,
    keptIn output: any OutputStoring,
  ) async -> KeptJudgement
}
