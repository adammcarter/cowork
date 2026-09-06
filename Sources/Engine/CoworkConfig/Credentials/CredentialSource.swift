/// Where a credential reference is answered from.
///
/// The file beside the configuration is the launcher-independent source: a
/// key sitting there answers however cowork was started. The process
/// environment is the fallback. Everything above Config depends on this.
public protocol CredentialSource: Sendable {
  /// The value for a reference, or nil when this source does not hold it.
  /// Throws when the source itself is at fault — untrusted, unreadable,
  /// malformed — which is never the same as not holding the name.
  func value(for reference: CredentialReference) throws(CredentialSourceFault) -> String?
}
