public enum LoadOutcome {
  case loaded(any ConfigurationDescribing)
  case refused([Refusal])

  public var configuration: (any ConfigurationDescribing)? {
    if case let .loaded(value) = self {
      return value
    }
    return nil
  }

  public var refusals: [Refusal] {
    if case let .refused(value) = self {
      return value
    }
    return []
  }
}
