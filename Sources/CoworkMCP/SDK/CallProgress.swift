import CoworkToolKit
internal import MCP

// @use-case:tools.sdk-session.a-waiting-question-reports-progress-only-while-it-is-open#progress-on-the-wire
/// One call's progress, sent through the SDK on the caller's progress token.
///
/// Every call opens at 0 of 1 and closes at 1 of 1, as the hand-rolled server
/// reports it. A report in between is a step the tool vouches for, numbered
/// 1, 2, … with no total, so the values only ever rise, and the close then
/// lands one past the last of them. A call without a token sends nothing.
actor CallProgress: ProgressReporting {
  private let context: Server.HandlerContext
  private var reported = 0

  init(context: Server.HandlerContext) {
    self.context = context
  }

  func begin() async {
    try? await context.reportProgress(0, total: 1)
  }

  func report(_ message: String) async {
    reported += 1
    try? await context.reportProgress(
      Double(reported),
      message: message,
    )
  }

  func end() async {
    let done = Double(reported + 1)
    try? await context.reportProgress(done, total: done)
  }
}

// @use-case:end tools.sdk-session.a-waiting-question-reports-progress-only-while-it-is-open#progress-on-the-wire
