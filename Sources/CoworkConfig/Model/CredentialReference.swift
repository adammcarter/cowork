/// Where a secret lives, never the secret: `env:NAME`.
public struct CredentialReference: Equatable, Sendable {
  /// The environment variable that holds the value.
  public let variable: String

  public init(variable: String) {
    self.variable = variable
  }

  /// Parses `env:NAME`; nil for anything else. Validation has already refused
  /// other spellings, so nil here is a programming error upstream.
  public init?(reference: String) {
    guard reference.hasPrefix("env:") else { return nil }
    variable = String(reference.dropFirst(4))
  }
}
