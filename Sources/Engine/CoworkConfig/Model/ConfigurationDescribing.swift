/// A whole loaded file. Everything above Config reads this and never a
/// document or a schema.
public protocol ConfigurationDescribing: Sendable {
  var schemaVersion: Int { get }
  var general: any GeneralDescribing { get }
  var providers: [String: any ProviderDescribing] { get }
  var clis: [String: any CLIDescribing] { get }
  var servers: [String: any ToolServerDescribing] { get }
  var profiles: [String: any ProfileDescribing] { get }
  var retention: any RetentionDescribing { get }
  /// Projects whose own `cowork.toml` may declare roles.
  var roleProjects: [String] { get }
}
