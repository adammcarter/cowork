import CoworkConfig

/// Builds the environment one worker starts with.
///
/// From the base up: the row's own `env` with tokens filled; then the row's
/// credential under its variable; then, when the dispatch names a fronted
/// provider, that provider's credential under its variable and no other's.
public protocol EnvironmentBuilding: Sendable {
  func build(
    for row: any CLIDescribing,
    providers: [String: any ProviderDescribing],
    fronting provider: String?,
    values: TokenValues,
  ) throws(EnvironmentRefusal) -> WorkerEnvironment
}
