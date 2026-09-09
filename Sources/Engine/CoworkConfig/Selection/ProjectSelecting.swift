public protocol ProjectSelecting: Sendable {
  func apply(
    _ document: [String: ConfigValue],
    to configuration: any ConfigurationDescribing,
  ) throws -> any ConfigurationDescribing
}
