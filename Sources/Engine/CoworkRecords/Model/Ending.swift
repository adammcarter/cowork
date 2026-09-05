import Foundation

/// How a dispatch ended, recorded once and never changed.
public struct Ending: Equatable, Sendable, Codable {
  public let state: DispatchState
  public let at: Date
  /// The worker's exit status, when it was a process that exited.
  public let exitStatus: Int32?
  /// One line in the worker's or cowork's words about why.
  public let reason: String?

  public init(state: DispatchState, at: Date, exitStatus: Int32? = nil, reason: String? = nil) {
    precondition(state.isEnding, "an ending must be an ending state")
    self.state = state
    self.at = at
    self.exitStatus = exitStatus
    self.reason = reason
  }
}
