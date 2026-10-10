struct SelectedConfiguration: ConfigurationDescribing {
  var restrictsModels: Bool {
    true
  }

  func lists(_ backend: String) -> Bool {
    if clis[backend] != nil {
      return true
    }
    return grants
      .contains {
        $0.providers.contains(backend) || $0.models.contains { $0.hasPrefix(backend + "/") }
      }
  }

  let base: any ConfigurationDescribing
  let grants: [any ProfileDescribing]
  var schemaVersion: Int {
    base.schemaVersion
  }

  var general: any GeneralDescribing {
    base.general
  }

  var retention: any RetentionDescribing {
    base.retention
  }

  var roleProjects: [String] {
    base.roleProjects
  }

  var servers: [String: any ToolServerDescribing] {
    base.servers
  }

  var profiles: [String: any ProfileDescribing] {
    [:]
  }

  var clis: [String: any CLIDescribing] {
    base.clis
      .filter { name, _ in grants.contains { $0.clis.contains(name) || $0.cliModels[name] != nil } }
  }

  var providers: [String: any ProviderDescribing] {
    base.providers.filter { name, _ in
      grants.contains { grant in
        grant.providers.contains(name) || grant.models.contains { $0.hasPrefix(name + "/") }
          || grant.cliModels.values.joined().contains { $0.hasPrefix(name + "/") }
      }
    }
  }

  func admissionFailure(for route: BackendRoute) -> RouteFailure? {
    let granted = grants.contains { grant in
      if route.endpoint {
        return grant.providers.contains(route.row) || grant.models
          .contains(route.row + "/" + (route.model ?? ""))
      }
      if let model = route.model {
        return grant.cliModels[route.row]?.contains(model) == true
      }
      return grant.clis.contains(route.row)
    }
    guard granted else { return .unavailable }
    return base.admissionFailure(for: route)
  }
}
