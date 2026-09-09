/// A retention bound that cannot be a byte count, or cannot be honoured.
public enum OutputCeilingFailure: Error, Equatable, Sendable {
  case negative(name: String, value: Int)
  /// A per-source ring larger than the root-wide live commitment bounds
  /// nothing: one dispatch alone would spend more than the root may hold.
  case exceedsCommitment(name: String, value: Int, commitment: String, allowed: Int)
}
