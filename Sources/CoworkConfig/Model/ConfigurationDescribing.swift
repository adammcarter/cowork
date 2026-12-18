/// A whole loaded file. Everything above Config reads this and never a
/// document or a schema.
public protocol ConfigurationDescribing: Sendable {
  var restrictsModels: Bool { get }
  func lists(_ backend: String) -> Bool
  func admits(_ route: BackendRoute) -> Bool
  /// The admission refusal for a resolved route, shared by launch and discovery.
  func admissionFailure(for route: BackendRoute) -> RouteFailure?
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

  func admits(_ route: BackendRoute) -> Bool {
    admissionFailure(for: route) == nil
  }

  // @use-case:backends.allowed-models.only-allowed-cli-models-are-admitted#code
  func admissionFailure(for route: BackendRoute) -> RouteFailure? {
    guard !route.endpoint, let allowed = clis[route.row]?.allowedModels else { return nil }
    guard let model = route.model, allowed.contains(model) else {
      return .modelNotAllowed(row: route.row, model: route.model, allowed: allowed)
    }
    return nil
  }
  // @use-case:end backends.allowed-models.only-allowed-cli-models-are-admitted#code
}
