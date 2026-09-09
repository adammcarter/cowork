public struct ProjectSelection: ProjectSelecting {
  public init() {}

  public func apply(
    _ document: [String: ConfigValue],
    to configuration: any ConfigurationDescribing,
  ) throws -> any ConfigurationDescribing {
    guard Set(document.keys).isSubset(of: ["profiles"]) else { throw RouteFailure.invalidSelection }
    guard let value = document["profiles"] else { return configuration }
    guard let names = value.strings,
          Set(names).count == names.count else { throw RouteFailure.invalidSelection }
    let profiles = try names.map { name in
      guard let profile = configuration.profiles[name] else { throw RouteFailure.invalidSelection }
      guard profile.clis.allSatisfy({ configuration.clis[$0] != nil }),
            profile.providers.allSatisfy({ configuration.providers[$0] != nil }),
            profile.cliModels.keys.allSatisfy({ configuration.clis[$0] != nil }),
            profile.cliModels.values.joined().allSatisfy({ !$0.isEmpty }),
            profile.models.allSatisfy({ model in
              let parts = model.split(
                separator: "/",
                maxSplits: 1,
                omittingEmptySubsequences: false,
              )
              return parts.count == 2 && !parts[1].isEmpty && configuration
                .providers[String(parts[0])] != nil
            }) else { throw RouteFailure.invalidSelection }
      return profile
    }
    return SelectedConfiguration(base: configuration, grants: profiles)
  }
}
