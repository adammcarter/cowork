import CoworkConfig
import CoworkRecords
import Foundation

/// Replays the kept stdout through the same capture an attached worker's bytes
/// pass through, so one parser and one verdict rule decide both.
package struct KeptStreamJudge: KeptStreamJudging {
  private let capture: WorkerCapture

  init(capture: WorkerCapture) {
    self.capture = capture
  }

  package func judge(
    _ ending: Ending,
    of id: DispatchID,
    keptIn output: any OutputStoring,
  ) async -> KeptJudgement {
    var capture = capture
    // An unreadable stream is judged as one that said nothing: the rule then
    // reports the answer absent rather than inventing one.
    if let kept = try? await output.read(.stdout, of: id) {
      capture.replay(kept.bytes)
    }
    _ = capture.finish()
    return KeptJudgement(
      ending: capture.judge(ending),
      continuation: capture.continuation,
    )
  }
}

package extension KeptStreamJudge {
  /// The rules frozen on a record at admission, so a successor judges an
  /// adopted worker as the daemon that launched it would have. Nil for a
  /// record with no row behind it (an endpoint dispatch) or a conversation,
  /// whose turns are judged by their own journal.
  init?(record: Record, secrets: Set<String>) {
    guard record.conversation == nil,
          let mode = record.outputRule.flatMap(OutputMode.init(rawValue:))
    else { return nil }
    let verdict = record.verdictRule.flatMap(VerdictRule.init(rawValue:)) ?? .exitCode
    let field = record.launchFacts?.backendSnapshot?.fields
      .first { $0.name == "continuation_field" }?.value
    self.init(capture: WorkerCapture(
      mode: mode,
      verdict: verdict,
      field: field == "absent" ? nil : field,
      secrets: secrets,
    ))
  }
}
