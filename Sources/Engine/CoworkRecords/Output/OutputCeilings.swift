/// How much captured output may be kept, from `[retention]`. Nil means no
/// ceiling, which is what a file that says nothing means.
public struct OutputCeilings: Equatable, Sendable {
  /// The most bytes one stream of one running dispatch keeps; older bytes go.
  public let liveBytesPerSource: Int?
  /// The most bytes every running dispatch keeps together.
  public let liveBytesTotal: Int?
  /// The most bytes of sealed output kept on disk; the oldest sealed go first.
  public let sealedBytesTotal: Int?

  public init(
    liveBytesPerSource: Int? = nil,
    liveBytesTotal: Int? = nil,
    sealedBytesTotal: Int? = nil,
  ) {
    self.liveBytesPerSource = liveBytesPerSource
    self.liveBytesTotal = liveBytesTotal
    self.sealedBytesTotal = sealedBytesTotal
  }

  public static let none = OutputCeilings()
}
