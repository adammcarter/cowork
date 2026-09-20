import CoworkConfig

public struct MockRefusingBackendCredentials: Credentials {
  public init() {}
  public func value(for reference: CredentialReference) throws(CredentialSourceFault) -> String? {
    throw .unreadable(path: "secret", reason: "secret")
  }
}
