public struct LedgerTag: Codable, Equatable, Sendable {
  public let value: String
  public let workers: Int

  public init(value: String, workers: Int) {
    self.value = value
    self.workers = workers
  }
}
