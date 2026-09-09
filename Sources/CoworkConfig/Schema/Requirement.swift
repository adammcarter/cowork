/// Whether a key must be present.
public enum Requirement: Equatable, Sendable {
  case required
  /// Optional, with the value used when absent — or `nil` when absence means
  /// "not this feature", which no default can stand in for.
  case optional(default: String?)
}
