import CoworkRecords

/// What a kept stream said about its worker: the ending, judged, and the
/// handle the stream named for continuing the work, if it named one.
package struct KeptJudgement: Sendable, Equatable {
  package let ending: Ending
  package let continuation: String?

  package init(ending: Ending, continuation: String?) {
    self.ending = ending
    self.continuation = continuation
  }
}
