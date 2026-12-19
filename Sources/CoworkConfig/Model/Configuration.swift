/// A whole loaded file, as loaded.
public struct Configuration: ConfigurationDescribing {
  public let schemaVersion: Int
  public let general: any GeneralDescribing
  public let providers: [String: any ProviderDescribing]
  public let clis: [String: any CLIDescribing]
  public let servers: [String: any ToolServerDescribing]
  public let retention: any RetentionDescribing

  public init(
    schemaVersion: Int,
    general: any GeneralDescribing,
    providers: [String: any ProviderDescribing] = [:],
    clis: [String: any CLIDescribing] = [:],
    servers: [String: any ToolServerDescribing] = [:],
    retention: any RetentionDescribing = Retention(),
  ) {
    self.schemaVersion = schemaVersion
    self.general = general
    self.providers = providers
    self.clis = clis
    self.servers = servers
    self.retention = retention
  }
}
