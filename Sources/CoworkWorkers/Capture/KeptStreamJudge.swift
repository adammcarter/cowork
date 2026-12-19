import CoworkConfig
import CoworkContract
import CoworkRecords
import Foundation

/// Feeds the kept stdout through the same capture an attached worker's pipe
/// feeds, through the same entry point, so one parser, one redactor and one
/// verdict rule decide both. The stream is walked in bounded chunks, so a
/// transcript of any size is never held whole.
package struct KeptStreamJudge: KeptStreamJudging {
  /// The most of the kept stream held at once.
  static let chunk = 65536
  private let capture: WorkerCapture

  init(capture: WorkerCapture) {
    self.capture = capture
  }

  // @use-case:workers.detached.a-detached-worker-ends-with-its-answer#kept-stream-fed-as-a-pipe
  package func judge(
    _ ending: Ending,
    of id: DispatchID,
    keptIn output: any OutputStoring,
  ) async -> KeptJudgement {
    var capture = capture
    var denials: [StreamDenial] = []
    var offset = 0
    // An unreadable stream ends the walk: what was read is judged, and a rule
    // that found nothing reports the answer absent rather than inventing one.
    while let chunk = try? await output.read(
      .stdout,
      of: id,
      from: offset,
      maximumBytes: Self.chunk,
    ), !chunk.isEmpty {
      // The transcript already holds these bytes, and the seal redacts it with
      // the same redactor, so what the pipe would have published is dropped.
      _ = capture.consume(chunk, stream: .stdout)
      denials += capture.takeDenials()
      offset += chunk.count
    }
    _ = capture.finish()
    denials += capture.takeDenials()
    return KeptJudgement(
      ending: capture.judge(ending),
      continuation: capture.continuation,
      denials: denials,
    )
  }

  // @use-case:end workers.detached.a-detached-worker-ends-with-its-answer#kept-stream-fed-as-a-pipe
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
