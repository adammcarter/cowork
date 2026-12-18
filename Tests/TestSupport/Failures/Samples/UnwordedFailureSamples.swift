import CoworkFailures

/// Every case of UnwordedFailure, built with a detail.
public enum UnwordedFailureSamples: FailureSampling {
  /// An error with no word, whose description is what it was given.
  struct Wordless: Error, CustomDebugStringConvertible {
    let said: String

    var debugDescription: String {
      said
    }
  }

  public enum Kind: String, CaseIterable, Sendable {
    case whole
  }

  public static func kind(of failure: UnwordedFailure) -> Kind {
    _ = failure
    return .whole
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> UnwordedFailure {
    switch kind {
    case .whole: UnwordedFailure(Wordless(said: detail))
    }
  }
}
