import CoworkConfig

/// The one builder.
public struct EnvironmentBuilder: EnvironmentBuilding {
  private let credentials: any Credentials
  private let filler: any TokenFilling

  public init(credentials: any Credentials, filler: any TokenFilling = Substitution()) {
    self.credentials = credentials
    self.filler = filler
  }

  public func build(
    for row: any CLIDescribing,
    providers: [String: any ProviderDescribing],
    fronting provider: String?,
    values: TokenValues,
  ) throws(EnvironmentRefusal) -> WorkerEnvironment {
    var variables = WorkerEnvironment.base
    for (name, value) in filler.fill(row.environment, with: values) {
      variables[name] = value
    }
    if let reference = row.credential {
      variables[reference.variable] = try resolve(reference)
    }
    if let provider {
      guard let endpoint = providers[provider] else { throw .unknownProvider(provider) }
      guard row.providers.contains(provider) else { throw .providerNotFronted(provider) }
      if let reference = endpoint.credential {
        variables[reference.variable] = try resolve(reference)
      }
    }
    return WorkerEnvironment(variables)
  }

  private func resolve(_ reference: CredentialReference) throws(EnvironmentRefusal) -> String {
    guard let value = credentials.value(for: reference) else {
      throw .credentialUnavailable(variable: reference.variable)
    }
    return value
  }
}
