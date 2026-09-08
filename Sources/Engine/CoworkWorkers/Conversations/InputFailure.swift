public enum InputFailure: Error, Equatable, Sendable {
  case closed
  case busy
  case failed
}
