/// How much captured output may be kept, from `[retention]`. Nil means no
/// ceiling, which is what a file that says nothing means.
public struct OutputCeilings: Equatable, Sendable {
  /// The most bytes one stream of one running dispatch keeps; older bytes go.
  public let liveBytesPerSource: Int?
  /// The most live bytes kept by dispatches whose output this store owns.
  public let liveBytesTotal: Int?
  /// The most bytes of sealed output kept on disk; the oldest sealed go first.
  public let sealedBytesTotal: Int?

  public init(
    liveBytesPerSource: Int? = nil,
    liveBytesTotal: Int? = nil,
    sealedBytesTotal: Int? = nil,
  ) throws(OutputCeilingFailure) {
    for (name, value) in [
      ("liveBytesPerSource", liveBytesPerSource),
      ("liveBytesTotal", liveBytesTotal),
      ("sealedBytesTotal", sealedBytesTotal),
    ] {
      if let value, value < 0 {
        throw .negative(name: name, value: value)
      }
    }
    self.liveBytesPerSource = liveBytesPerSource
    self.liveBytesTotal = liveBytesTotal
    self.sealedBytesTotal = sealedBytesTotal
  }

  public init() {
    liveBytesPerSource = nil
    liveBytesTotal = nil
    sealedBytesTotal = nil
  }

  public static let none = OutputCeilings()
}
