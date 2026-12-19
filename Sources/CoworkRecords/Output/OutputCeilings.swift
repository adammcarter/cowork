import CoworkContract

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
    if let perSource = liveBytesPerSource, let total = liveBytesTotal, perSource > total {
      throw .exceedsCommitment(
        name: "liveBytesPerSource",
        value: perSource,
        commitment: "liveBytesTotal",
        allowed: total,
      )
    }
    self.liveBytesPerSource = liveBytesPerSource
    self.liveBytesTotal = liveBytesTotal
    self.sealedBytesTotal = sealedBytesTotal
  }

  /// What one dispatch commits while it runs: a ring on each of its two
  /// channels. Nil where no ring was configured, which commits nothing.
  public var liveBytesPerDispatch: Int? {
    liveBytesPerSource.map { $0 * WorkerStream.allCases.count }
  }

  public init() {
    liveBytesPerSource = nil
    liveBytesTotal = nil
    sealedBytesTotal = nil
  }

  public static let none = OutputCeilings()
}
