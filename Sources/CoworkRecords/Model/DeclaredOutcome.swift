import Foundation

/// The worker's once-only report, distinct from process exit evidence.
public struct DeclaredOutcome: Codable, Equatable, Sendable {
  public let outcome: DispatchState
  public let summary: String
  public let deliverables: [DeclaredDeliverable]
  public init(outcome: DispatchState, summary: String, deliverables: [DeclaredDeliverable]) {
    self.outcome = outcome
    self.summary = summary
    self.deliverables = deliverables
  }

  public func validate() throws(ConversationFailure) {
    guard [.succeeded, .failed, .needsInput, .blocked].contains(outcome),
          deliverables.count <= 32,
          !([summary] + deliverables.flatMap { [$0.name, $0.detail] })
          .contains(where: { $0.contains("\u{0}") }),
          let bytes = try? JSONEncoder().encode(self), bytes.count <= 65536
    else { throw .invalidInput }
  }

  public func weighing(_ ending: Ending) -> Ending {
    guard ending.state == .succeeded || ending.state == .failed else { return ending }
    let state = outcome == .succeeded && ending.exitStatus != nil && ending.exitStatus != 0
      ? DispatchState.failed : outcome
    let exit = ending.exitStatus.map(String.init) ?? "unobserved"
    let facts = "declared: \(outcome.rawValue); process exit: \(exit); \(summary)"
    return Ending(
      state: state,
      at: ending.at,
      exitStatus: ending.exitStatus,
      reason: facts + (ending.reason.map { "; " + $0 } ?? ""),
      detail: ending.detail,
    )
  }
}
