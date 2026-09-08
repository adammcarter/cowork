public enum CompletionCut: String, Sendable {
  case decision
  case duringStop
  case beforeSeal
  case afterSeal

  public var stops: Bool {
    self == .decision || self == .duringStop
  }
}
