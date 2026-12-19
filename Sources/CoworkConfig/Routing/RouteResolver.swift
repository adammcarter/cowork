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
    guard !name.isEmpty, !name.contains("\u{0}"), name.utf8.count <= 4096 else {
      throw RouteFailure.malformed
    }
    if configuration.clis[name] != nil {
      let route = BackendRoute(row: name, model: nil, provider: nil, endpoint: false)
      // Fronting rows still need a provider/model choice.
      guard configuration.clis[name]?.providers.isEmpty == true
      else { throw RouteFailure.providerRequired }
      return try admitted(route, in: configuration)
    }
    let parts = name.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
      .map(String.init)
    guard let row = parts.first, !row.isEmpty, !name.contains("\u{0}"),
          name.utf8.count <= 4096,
          parts.count == 1 || !parts[1].isEmpty else { throw RouteFailure.malformed }
    let model = parts.count == 2 ? parts[1] : nil
    let route: BackendRoute
    if configuration.providers[row] != nil {
      guard model != nil else { throw RouteFailure.modelRequired }
      route = BackendRoute(row: row, model: model, provider: row, endpoint: true)
    } else if let cli = configuration.clis[row] {
      let provider = try frontedProvider(cli, model: model, configuration: configuration)
      route = BackendRoute(row: row, model: model, provider: provider, endpoint: false)
    } else {
      // @use-case:backends.routing.a-name-nothing-configures-is-refused-as-unknown#no-visible-row
      throw RouteFailure.unknown
      // @use-case:end backends.routing.a-name-nothing-configures-is-refused-as-unknown#no-visible-row
    }
    return try admitted(route, in: configuration)
  }

  private func admitted(
    _ route: BackendRoute,
    in configuration: any ConfigurationDescribing,
  ) throws -> BackendRoute {
    guard configuration.admits(route) else {
      throw configuration.admissionFailure(for: route) ?? .unavailable
    }
    return route
  }

  private func frontedProvider(
    _ cli: any CLIDescribing,
    model: String?,
    configuration: any ConfigurationDescribing,
  ) throws -> String? {
    guard !cli.providers.isEmpty else { return nil }
    guard let model else { throw RouteFailure.providerRequired }
    let front = model.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
    guard front.count == 2, !front[0].isEmpty, !front[1].isEmpty else {
      throw RouteFailure.providerRequired
    }
    let provider = String(front[0])
    guard cli.providers.contains(provider), configuration.providers[provider] != nil else {
      throw RouteFailure.providerNotFronted
    }
    return provider
  }
}
