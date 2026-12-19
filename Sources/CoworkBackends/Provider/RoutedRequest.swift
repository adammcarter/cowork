import CoworkConfig
import CoworkContract
import CoworkWorkers

enum RoutedRequest {
  static func make(_ request: LaunchRequest, route: BackendRoute) -> LaunchRequest {
    request.updating {
      $0.invocation = request.invocation.updating { $0.model = route.model }
      $0.provider = route.provider
    }
  }
}
