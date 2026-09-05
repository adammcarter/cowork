/// Turns a document into a loaded configuration, or every refusal it earns.
///
/// One list: the faults the shape check finds and the faults only a loader can
/// see arrive together, so the person editing the file fixes everything in one
/// pass rather than discovering a second layer after the first is clean.
public protocol ConfigurationLoading: Sendable {
  func load(_ document: [String: ConfigValue]) -> LoadOutcome
}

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
