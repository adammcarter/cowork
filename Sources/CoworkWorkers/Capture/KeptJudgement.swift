import CoworkContract
import CoworkRecords

/// What a kept stream said about its worker: the ending, judged, the handle
/// the stream named for continuing the work, and the refusals it reported.
package struct KeptJudgement: Sendable, Equatable {
  package let ending: Ending
  package let continuation: String?
  package let denials: [StreamDenial]

  package init(ending: Ending, continuation: String?, denials: [StreamDenial] = []) {
    self.ending = ending
    self.continuation = continuation
    self.denials = denials
  }
}
