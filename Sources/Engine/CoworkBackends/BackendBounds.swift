public struct BackendBounds: Sendable {
  public let outputBytes: Int
  public let catalogueTime: Duration
  public let httpTime: Duration
  public let proofTime: Duration
  public init(
    outputBytes: Int = 256 * 1024,
    catalogueTime: Duration = .seconds(20),
    httpTime: Duration = .seconds(10),
    proofTime: Duration = .seconds(60),
  ) {
    self.outputBytes = min(max(1, outputBytes), 256 * 1024)
    self.catalogueTime = min(max(.milliseconds(1), catalogueTime), .seconds(20))
    self.httpTime = min(max(.milliseconds(1), httpTime), .seconds(10))
    self.proofTime = min(max(.milliseconds(1), proofTime), .seconds(60))
  }
}
