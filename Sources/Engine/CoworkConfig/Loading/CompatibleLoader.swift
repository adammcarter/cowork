/// Translates legacy documents explicitly before the strict versioned loader.
public struct CompatibleLoader: ConfigurationLoading {
  public init() {}

  public func load(_ document: [String: ConfigValue]) -> LoadOutcome {
    let unsupported = LegacyTranslation.unsupported(in: document)
    guard unsupported.isEmpty else { return .refused(unsupported) }
    return V1Loader().load(LegacyTranslation.translate(document))
  }
}
