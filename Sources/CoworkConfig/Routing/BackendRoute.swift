public struct BackendRoute: Sendable, Equatable {
  public let row: String
  public let model: String?
  public let provider: String?
  public let endpoint: Bool
}
