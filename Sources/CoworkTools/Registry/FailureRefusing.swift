import CoworkFailures
import CoworkToolKit

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#refuse
/// Something that answers a tool call when its work threw. What went wrong is
/// named by its word; a fault, or a failure that knows more than its word, is
/// written down through `failures`, the session's own log; and the client is
/// answered the word alone.
protocol FailureRefusing: Sendable {
  var failures: any FailureReporting { get }
}

extension FailureRefusing {
  /// The answer to a call whose work threw `error`. The tool's own refusal is
  /// answered as the tool worded it, and a daemon's answer as the daemon said
  /// it; anything else says its word, or `failure.unworded`, and never its
  /// description.
  func refuse(_ error: any Error) async -> ToolResult {
    switch error {
    case let failure as ToolFailure:
      return failure.result
    case let answered as DaemonAnswered:
      return WriteResult.refusal(answered.result)
    default:
      let failure = naming(error)
      await writeDown(failure)
      return ToolResult(said: failure.said)
    }
  }

  /// `error` as a failure that says a word: a cancelled call says
  /// task.cancelled, and an error with no word of its own failure.unworded.
  func naming(_ error: any Error) -> any FailureNaming {
    error is CancellationError ? SessionFailure.taskCancelled : UnwordedFailure.naming(error)
  }

  /// Writes `failure` to the session's log when it is a fault or knows more
  /// than its word; a plain refusal is already all said by its word.
  func writeDown(_ failure: any FailureNaming) async {
    guard failure.word.kind == .fault || failure.detail != nil else { return }
    await failures.report(failure)
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#refuse
