public struct CatalogueModel: Codable, Equatable, Sendable {
  public let id: String
  public let efforts: [String]
  public let defaultEffort: String?
  public init(id: String, efforts: [String] = [], defaultEffort: String? = nil) {
    self.id = id
    self.efforts = efforts
    self.defaultEffort = defaultEffort
  }
}
