public struct RouteResolver: RouteResolving {
  public init() {}

  public func discoveryRow(
    _ name: String,
    in configuration: any ConfigurationDescribing,
  ) throws -> String {
    if !name.contains("/"), !name.isEmpty, configuration.lists(name),
       configuration.clis[name] != nil || configuration.providers[name] != nil
    {
      return name
    }
    let route = try resolve(name, in: configuration)
    guard configuration.lists(route.row) else { throw RouteFailure.unavailable }
    return route.row
  }

  public func resolve(
    _ name: String,
    in configuration: any ConfigurationDescribing,
  ) throws -> BackendRoute {
    let parts = name.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
      .map(String.init)
    guard let row = parts.first, !row.isEmpty, !name.contains("\u{0}"),
          name.utf8.count <= 4096,
          parts.count == 1 || !parts[1].isEmpty else { throw RouteFailure.malformed }
    let model = parts.count == 2 ? parts[1] : nil
    let route: BackendRoute
    if let cli = configuration.clis[row] {
      var provider: String?
      if !cli.providers.isEmpty {
        guard let model else { throw RouteFailure.providerRequired }
        let front = model.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard front.count == 2, !front[0].isEmpty,
              !front[1].isEmpty else { throw RouteFailure.providerRequired }
        provider = String(front[0])
        guard cli.providers.contains(String(front[0])),
              configuration.providers[String(front[0])] != nil
        else {
          throw RouteFailure.providerNotFronted
        }
      }
      route = BackendRoute(row: row, model: model, provider: provider, endpoint: false)
    } else if configuration.providers[row] != nil {
      guard model != nil else { throw RouteFailure.modelRequired }
      route = BackendRoute(row: row, model: model, provider: row, endpoint: true)
    } else {
      throw RouteFailure.unavailable
    }
    guard configuration.admits(route) else { throw RouteFailure.unavailable }
    return route
  }
}
