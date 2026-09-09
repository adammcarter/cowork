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
    var secrets: Set<String> = []
    for (name, value) in filler.fill(row.environment, with: values) {
      guard EnvironmentVariableName.isValid(name) else { throw .invalidVariable(variable: name) }
      guard !ProtectedVariables.isProtected(name) else { throw .protectedVariable(variable: name) }
      variables[name] = value
    }
    if let reference = row.credential {
      let value = try resolve(reference)
      secrets.insert(value)
      variables[reference.variable] = value
    }
    if let provider {
      guard let endpoint = providers[provider] else { throw .unknownProvider(provider) }
      guard row.providers.contains(provider) else { throw .providerNotFronted(provider) }
      if let reference = endpoint.credential {
        let value = try resolve(reference)
        secrets.insert(value)
        variables[reference.variable] = value
      }
    }
    return WorkerEnvironment(variables, resolvedSecrets: secrets)
  }

  private func resolve(_ reference: CredentialReference) throws(EnvironmentRefusal) -> String {
    guard !ProtectedVariables.isProtected(reference.variable) else {
      throw .protectedVariable(variable: reference.variable)
    }
    let resolved: String?
    do { resolved = try credentials.value(for: reference) } catch { throw .credentialSource(error) }
    guard let resolved else { throw .credentialUnavailable(variable: reference.variable) }
    return resolved
  }
}
