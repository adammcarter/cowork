import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#spoken
public extension SaidFailure {
  /// The one line a failure says to a client: whose it is, its word, and the
  /// id of the dispatch or task it is about when there is one.
  var spoken: String {
    "\(word.kind.rawValue): \(word.text)" + (id.map { " id=" + $0 } ?? "")
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#spoken
