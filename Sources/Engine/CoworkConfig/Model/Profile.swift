/// A `[profile.<id>]` row, as loaded.
public struct Profile: ProfileDescribing {
  public let clis: [String]
  public let providers: [String]
  public let models: [String]
  public let cliModels: [String: [String]]
  public init(
    clis: [String] = [],
    providers: [String] = [],
    models: [String] = [],
    cliModels: [String: [String]] = [:],
  ) {
    self.clis = clis
    self.providers = providers
    self.models = models
    self.cliModels = cliModels
  }
}
