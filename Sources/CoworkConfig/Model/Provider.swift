/// A `[provider.<id>]` row, as loaded.
public struct Provider: ProviderDescribing {
  public let kind: ProviderKind
  public let baseURL: String
  public let chatPath: String?
  public let modelsPath: String?
  public let credential: CredentialReference?

  public init(
    kind: ProviderKind,
    baseURL: String,
    chatPath: String? = nil,
    modelsPath: String? = nil,
    credential: CredentialReference? = nil,
  ) {
    self.kind = kind
    self.baseURL = baseURL
    self.chatPath = chatPath
    self.modelsPath = modelsPath
    self.credential = credential
  }
}
