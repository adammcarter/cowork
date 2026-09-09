public struct ProofAttempt: Codable, Equatable, Sendable {
  public let outcome: String
  public let ending: String
  public init(outcome: String, ending: String) {
    self.outcome = outcome
    self.ending = ending
  }
}
