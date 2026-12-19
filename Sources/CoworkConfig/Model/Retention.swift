/// `[retention]`, as loaded.
public struct Retention: RetentionDescribing {
  public let ttlSeconds: Int?
  public let liveBytesPerSource: Int?
  public let liveBytesTotal: Int?
  public let sealedBytesTotal: Int?
  public init(
    ttlSeconds: Int? = nil,
    liveBytesPerSource: Int? = nil,
    liveBytesTotal: Int? = nil,
    sealedBytesTotal: Int? = nil,
  ) {
    self.ttlSeconds = ttlSeconds
    self.liveBytesPerSource = liveBytesPerSource
    self.liveBytesTotal = liveBytesTotal
    self.sealedBytesTotal = sealedBytesTotal
  }
}
