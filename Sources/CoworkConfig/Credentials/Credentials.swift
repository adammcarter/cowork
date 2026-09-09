/// Answers a credential reference with its value, absence, or a source fault. The file beside
/// the configuration and the process environment are the adopters that ship;
/// a test's dictionary is another.
public protocol Credentials: Sendable {
  func value(for reference: CredentialReference) throws(CredentialSourceFault) -> String?
}
