import Foundation

/// How a dispatch ended, recorded once and never changed.
public struct Ending: Equatable, Sendable, Codable {
  public let state: DispatchState
  public let at: Date
  /// The worker's exit status, when it was a process that exited.
  public let exitStatus: Int32?
  /// One line in the worker's or cowork's words about why.
  public let reason: String?
  /// What an extractor made of the transcript, when the row declared one.
  ///
  /// The transcript is what the worker wrote, and it is written as the worker
  /// writes it so anyone may watch the work happen. That leaves the answer
  /// somewhere: a caller that asked for `stream_json_result` wants the result,
  /// not several thousand frames with the result inside one of them. It is
  /// kept here, beside the state it justifies, rather than written over the
  /// bytes it was read from.
  ///
  /// Absent on a raw row, where the transcript already is the answer, and on a
  /// row whose stream never yielded one.
  public let answer: String?
  /// What a failure that ended the dispatch said in any words: a path, the
  /// system's text. The reason holds its word; this is kept beside it for the
  /// command line and is never sent to a client.
  public let detail: String?

  public init(
    state: DispatchState,
    at: Date,
    exitStatus: Int32? = nil,
    reason: String? = nil,
    answer: String? = nil,
    detail: String? = nil,
  ) {
    precondition(state.isEnding, "an ending must be an ending state")
    self.state = state
    self.at = at
    self.exitStatus = exitStatus
    self.reason = reason
    self.answer = answer
    self.detail = detail
  }

  /// The same ending answering with `answer` in place of what it held.
  public func answering(_ answer: String) -> Ending {
    Ending(
      state: state,
      at: at,
      exitStatus: exitStatus,
      reason: reason,
      answer: answer,
      detail: detail,
    )
  }

  /// The same ending with nothing kept beside its word: what the daemon sends.
  public var withoutDetail: Ending {
    Ending(state: state, at: at, exitStatus: exitStatus, reason: reason, answer: answer)
  }
}
