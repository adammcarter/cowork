/// A retention bound that cannot be a byte count.
public enum OutputCeilingFailure: Error, Equatable, Sendable {
  case negative(name: String, value: Int)
}
