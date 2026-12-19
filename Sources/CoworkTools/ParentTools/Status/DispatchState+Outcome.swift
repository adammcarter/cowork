import CoworkContract

// @use-case:tools.sdk-session.an-ended-dispatch-answers-in-mcp-shape#outcome
extension DispatchState {
  /// An ending an MCP client is told is an error: the worker failed, was
  /// stopped, ran out of time, declared itself blocked, or was lost to cowork.
  /// A worker that succeeded, or ended needing its caller, did not fail; a
  /// dispatch still under way has not ended at all.
  var isUnsuccessfulEnding: Bool {
    switch self {
    case .failed, .cancelled, .timedOut, .blocked, .orphaned, .lost: true
    case .succeeded, .needsInput, .queued, .launching, .running: false
    }
  }
}

// @use-case:end tools.sdk-session.an-ended-dispatch-answers-in-mcp-shape#outcome
