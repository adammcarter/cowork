public protocol RouteResolving: Sendable {
  func discoveryRow(_ name: String, in configuration: any ConfigurationDescribing) throws -> String
  func resolve(_ name: String, in configuration: any ConfigurationDescribing) throws -> BackendRoute
}
