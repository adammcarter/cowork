public struct CapabilityProof: Codable, Equatable, Sendable {
  public let backend: String
  public let attempts: [ProofAttempt]
  public var proven: Bool {
    attempts.contains { $0.outcome == "proof" }
  }

  public init(backend: String, attempts: [ProofAttempt]) {
    self.backend = backend
    self.attempts = attempts
  }
}
