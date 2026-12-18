import CoworkTransport

/// A registry reply belongs to one request on one connection.
public struct SessionAnswer: Codable, Sendable {
  private enum CodingKeys: String, CodingKey {
    case request
    case result
  }

  public let request: String
  public let result: RegistryResult

  public init(request: String, result: RegistryResult) {
    self.request = request
    self.result = result
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(ClientExcerpt.of(request), forKey: .request)
    try container.encode(
      RegistryDiagnostics.bound(StoredDetail.withheld(result)),
      forKey: .result,
    )
  }
}
