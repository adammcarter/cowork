import CoworkConfig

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

extension BackendCatalogue {
  // @use-case:backends.allowed-models.catalogues-offer-only-admitted-models#filter
  func selected(by configuration: any ConfigurationDescribing) -> BackendCatalogue {
    guard configuration.restrictsModels || configuration.clis[backend]?.allowedModels != nil
    else { return self }
    let resolver = RouteResolver()
    func allowed(_ model: String) -> Bool {
      (try? resolver.resolve(backend + "/" + model, in: configuration)) != nil
    }
    return BackendCatalogue(
      backend: backend,
      models: models.filter { allowed($0.id) },
      transcript: transcript?.filter { allowed($0) },
      defaultModel: defaultModel.flatMap { allowed($0) ? $0 : nil },
      fault: fault,
    )
  }
  // @use-case:end backends.allowed-models.catalogues-offer-only-admitted-models#filter
}
