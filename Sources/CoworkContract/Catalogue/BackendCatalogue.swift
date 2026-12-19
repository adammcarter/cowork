public struct BackendCatalogue: Codable, Equatable, Sendable {
  public let backend: String
  public let models: [CatalogueModel]
  public let transcript: [String]?
  public let defaultModel: String?
  public let fault: BackendFailure?
  public init(
    backend: String,
    models: [CatalogueModel] = [],
    transcript: [String]? = nil,
    defaultModel: String? = nil,
    fault: BackendFailure? = nil,
  ) {
    self.backend = backend
    self.models = models
    self.transcript = transcript
    self.defaultModel = defaultModel
    self.fault = fault
  }
}
