/// A whole loaded file. Everything above Config reads this and never a
/// document or a schema.
public protocol ConfigurationDescribing: Sendable {
  var restrictsModels: Bool { get }
  func lists(_ backend: String) -> Bool
  func admits(_ route: BackendRoute) -> Bool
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

public extension ConfigurationDescribing {
  var restrictsModels: Bool {
    false
  }

  func lists(_: String) -> Bool {
    true
  }

  func admits(_: BackendRoute) -> Bool {
    true
  }
}
