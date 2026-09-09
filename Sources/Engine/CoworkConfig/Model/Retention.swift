/// `[retention]`, as loaded.
public struct Retention: RetentionDescribing {
  public let ttlSeconds: Int?
  public let liveBytesPerSource: Int?
  public let liveBytesTotal: Int?
  public let liveMirrorBytesPerSource: Int?
  public let liveMirrorBytesTotal: Int?
  public let sealedBytesTotal: Int?
  public init(
    ttlSeconds: Int? = nil,
    liveBytesPerSource: Int? = nil,
    liveBytesTotal: Int? = nil,
    liveMirrorBytesPerSource: Int? = nil,
    liveMirrorBytesTotal: Int? = nil,
    sealedBytesTotal: Int? = nil,
  ) {
    self.ttlSeconds = ttlSeconds
    self.liveBytesPerSource = liveBytesPerSource
    self.liveBytesTotal = liveBytesTotal
    self.liveMirrorBytesPerSource = liveMirrorBytesPerSource
    self.liveMirrorBytesTotal = liveMirrorBytesTotal
    self.sealedBytesTotal = sealedBytesTotal
  }
}
