import CoworkContract
import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#session-failure-word
/// The words the session process says of its own: until now each was a
/// string literal or a sentence at the place it was answered.
public enum SessionFailure: FailureNaming, Equatable {
  /// The task was cancelled.
  case taskCancelled
  /// The daemon did not answer.
  case daemonUnreachable
  /// The watch on a dispatch ended; the dispatch was not stopped.
  case daemonLost(DispatchID)
  /// A worker's session or tool was started without the worker's own id: the
  /// one owner of worker.identity_missing.
  case workerIdentityMissing
  /// The daemon answered with something the session did not ask for.
  case unexpectedAnswer
  /// The daemon would not take the session, and what it said.
  case introductionFailed(String)

  public var word: FailureWord {
    switch self {
    case .taskCancelled: .refused("task.cancelled")
    case .daemonUnreachable: .fault("daemon.unreachable")
    case .daemonLost: .fault("daemon.lost")
    case .workerIdentityMissing: .refused("worker.identity_missing")
    case .unexpectedAnswer: .fault("daemon.unexpected_answer")
    case .introductionFailed: .fault("daemon.introduction_failed")
    }
  }

  public var subject: String? {
    guard case let .daemonLost(id) = self else { return nil }
    return id.value
  }

  public var detail: String? {
    switch self {
    case let .introductionFailed(said): said
    case .workerIdentityMissing: "COWORK_DISPATCH_ID is not set"
    default: nil
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#session-failure-word
