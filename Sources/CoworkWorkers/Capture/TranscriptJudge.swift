import CoworkConfig
import CoworkRecords
import Foundation

// @use-case:workers.capture.a-detached-transcript-is-judged-when-its-worker-ends#judge
/// What a detached worker's own transcript makes of its ending.
///
/// An explicitly detached worker's stdout goes from the kernel straight to the
/// record, so no run reads it as it is written. Once the worker has gone, the
/// whole transcript is read back through the extractor its row named and
/// judged as a live run judges what it reads: the same answer, redacted, the
/// same state and the same reasons. The extractor and verdict are the ones
/// frozen on the record at admission, so a changed configuration never
/// rejudges a dispatch.
package struct TranscriptJudge: Sendable {
  private let capture: WorkerCapture

  /// Nil for a transcript cowork piped, which was judged as it arrived.
  package init?(record: Record, secrets: Set<String>) {
    guard record.launchFacts?.workers == "detached",
          record.launchFacts?.attachmentProvenance == .explicit,
          let mode = record.outputRule.flatMap(OutputMode.init(rawValue:))
    else { return nil }
    capture = WorkerCapture(
      mode: mode,
      verdict: record.verdictRule.flatMap(VerdictRule.init(rawValue:)) ?? .exitCode,
      secrets: secrets,
    )
  }

  package func judge(
    _ ending: Ending,
    of id: DispatchID,
    reading output: any OutputStoring,
  ) async -> Ending {
    var capture = capture
    if let transcript = try? await output.read(.stdout, of: id).bytes {
      capture.read(transcript: transcript)
    }
    _ = capture.finish()
    return capture.judge(ending)
  }
}

// @use-case:end workers.capture.a-detached-transcript-is-judged-when-its-worker-ends#judge
