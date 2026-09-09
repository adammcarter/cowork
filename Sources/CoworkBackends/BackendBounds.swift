public struct BackendBounds: Sendable {
  public let outputBytes: Int
  public let catalogueTime: Duration
  public let httpTime: Duration
  public let proofTime: Duration
  /// One reachability probe. Short on purpose: a listing is something a caller
  /// waits on, and a hanging endpoint may not hold the whole answer up.
  public let probeTime: Duration
  public init(
    outputBytes: Int = 256 * 1024,
    catalogueTime: Duration = .seconds(20),
    httpTime: Duration = .seconds(10),
    proofTime: Duration = .seconds(60),
    probeTime: Duration = .seconds(3),
  ) {
    self.probeTime = min(max(.milliseconds(1), probeTime), .seconds(3))
    self.outputBytes = min(max(1, outputBytes), 256 * 1024)
    self.catalogueTime = min(max(.milliseconds(1), catalogueTime), .seconds(20))
    self.httpTime = min(max(.milliseconds(1), httpTime), .seconds(10))
    self.proofTime = min(max(.milliseconds(1), proofTime), .seconds(60))
  }
}
