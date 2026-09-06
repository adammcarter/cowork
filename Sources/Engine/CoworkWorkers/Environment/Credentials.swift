import CoworkConfig

/// Answers a credential reference with its value, or nothing. The launcher's
/// own environment is one adopter; a test's dictionary is another.
public protocol Credentials: Sendable {
  func value(for reference: CredentialReference) -> String?
}

/// The credentials in a dictionary of environment variables.
public struct EnvironmentCredentials: Credentials {
  private let environment: [String: String]

  public init(_ environment: [String: String]) {
    self.environment = environment
  }

  public func value(for reference: CredentialReference) -> String? {
    environment[reference.variable]
  }
}
