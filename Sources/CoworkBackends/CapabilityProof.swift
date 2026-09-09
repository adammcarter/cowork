public struct CapabilityProof: Codable, Equatable, Sendable {
  /// THE WHOLE NAME THE CALLER ASKED ABOUT, model suffix included. A caller who
  /// asked about `row/model` and got back `row` cannot tell which model was
  /// proven, and an answer that quietly widens the question is worse than no
  /// answer.
  public let backend: String
  public let attempts: [ProofAttempt]
  /// False where the configuration would not admit the row: nothing was run, and
  /// saying "not proven" would be a claim about the backend rather than about
  /// cowork's own refusal to try it.
  public let attempted: Bool
  public var proven: Bool {
    attempted && attempts.contains { $0.outcome == "proof" }
  }

  /// `proven`, `not_proven`, or `not_attempted` — three states, because the row
  /// nobody ran is not the row that ran and failed.
  public var hands: String {
    guard attempted else { return "not_attempted" }
    return proven ? "proven" : "not_proven"
  }

  /// How the answer was come by, never a recommendation.
  public var basis: String {
    guard attempted else { return "configuration_rejected" }
    return proven ? "written_file" : "dispatch"
  }

  public init(backend: String, attempts: [ProofAttempt], attempted: Bool = true) {
    self.backend = backend
    self.attempts = attempts
    self.attempted = attempted
  }
}
