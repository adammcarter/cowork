import CoworkConfig

public struct RefusingBackendCredentials: Credentials {
  public init() {}
  public func value(for reference: CredentialReference) throws(CredentialSourceFault) -> String? {
    throw .unreadable(path: "secret", reason: "secret")
  }
}
