/// One `[provider.<id>]` row: an HTTP endpoint.
public protocol ProviderDescribing: Sendable {
  var kind: ProviderKind { get }
  var baseURL: String { get }
  var chatPath: String? { get }
  var modelsPath: String? { get }
  var credential: CredentialReference? { get }
}
