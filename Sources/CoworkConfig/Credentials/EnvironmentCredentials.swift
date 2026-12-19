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
