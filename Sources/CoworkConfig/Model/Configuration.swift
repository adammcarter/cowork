/// A whole loaded file, as loaded.
public struct Configuration: ConfigurationDescribing {
  public let schemaVersion: Int
  public let general: any GeneralDescribing
  public let providers: [String: any ProviderDescribing]
  public let clis: [String: any CLIDescribing]
  public let servers: [String: any ToolServerDescribing]
  public let profiles: [String: any ProfileDescribing]
  public let retention: any RetentionDescribing
  public let roleProjects: [String]

  public init(
    schemaVersion: Int,
    general: any GeneralDescribing,
    providers: [String: any ProviderDescribing] = [:],
    clis: [String: any CLIDescribing] = [:],
    servers: [String: any ToolServerDescribing] = [:],
    profiles: [String: any ProfileDescribing] = [:],
    retention: any RetentionDescribing = Retention(),
    roleProjects: [String] = [],
  ) {
    self.schemaVersion = schemaVersion
    self.general = general
    self.providers = providers
    self.clis = clis
    self.servers = servers
    self.profiles = profiles
    self.retention = retention
    self.roleProjects = roleProjects
  }
}
