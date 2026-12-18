/// Whose a failure is to fix.
public enum FailureKind: String, Codable, Sendable, CaseIterable {
  /// The caller's: it asked for something cowork will not do.
  case refused
  /// Cowork's or the system's: the caller asked for something reasonable.
  case fault
}
