public enum LedgerMembership: Equatable, Sendable {
  case excluded
  case confirmed
  case unknown([String])
}
