import CoworkToolKit

// @use-case:tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#line
extension DiagnosticReporting {
  /// The event as one stderr line: `cowork: <level> <event>`, the dispatch,
  /// then each field. Every value passes the one escape grammar and the echo
  /// bound once, so text found on disk can neither break the line nor run on.
  var line: String {
    var words = ["cowork:", level.rawValue, Excerpt.of(event)]
    if let dispatch {
      words.append("dispatch=" + Excerpt.of(dispatch))
    }
    return (words + rendered).joined(separator: " ")
  }

  /// The event as the status line of the task watching its dispatch: the
  /// event word and its fields, without the dispatch the task already names.
  var statusLine: String {
    ([Excerpt.of(event)] + rendered).joined(separator: " ")
  }

  private var rendered: [String] {
    fields.map { $0.name + "=" + Excerpt.of($0.value) }
  }
}

// @use-case:end tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#line
