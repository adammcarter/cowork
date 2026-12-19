import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkWorkers

public func routedLauncher(
  configuration: any ConfigurationDescribing,
  cli: any Launching,
  provider: any Launching,
) -> any Launching {
  RoutedLauncher(configuration: configuration, cli: cli, provider: provider)
}

struct RoutedLauncher: Launching {
  let configuration: any ConfigurationDescribing
  let cli: any Launching
  let provider: any Launching

  func launch(
    _ request: LaunchRequest,
    as row: String,
  ) async throws(LaunchRefusal) -> any LaunchHandle {
    let name = row.contains("/") ? row : row + (request.invocation.model.map { "/" + $0 } ?? "")
    let route: BackendRoute
    do { route = try RouteResolver().resolve(name, in: configuration) } catch {
      throw .choice(.route(error as? RouteFailure ?? .unavailable))
    }
    if let selected = request.provider, selected != route.provider {
      throw .choice(.provider(.providerMismatch))
    }
    return try await (route.endpoint ? provider : cli).launch(
      RoutedRequest.make(request, route: route),
      as: route.row,
    )
  }
}
