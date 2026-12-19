// @use-case:tools.rendering.no-failure-detail-reaches-the-client#unworded
/// An error that has no word of its own, said as `failure.unworded`.
///
/// Its description is its detail: written to stderr, never sent.
public struct UnwordedFailure: FailureNaming {
  public let word = FailureWord.unworded
  public let detail: String?

  public init(_ error: any Error) {
    detail = String(reflecting: error)
  }

  /// The error as a failure that can say a word: itself when it can, otherwise
  /// `failure.unworded` with its description as the detail.
  public static func naming(_ error: any Error) -> any FailureNaming {
    error as? any FailureNaming ?? UnwordedFailure(error)
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unworded
