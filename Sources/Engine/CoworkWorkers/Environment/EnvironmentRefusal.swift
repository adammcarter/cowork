/// Why an environment cannot be built for a dispatch.
public enum EnvironmentRefusal: Error, Equatable, Sendable {
  /// The row names a credential and the launcher's environment has no value
  /// for it. Said by variable, never by value.
  case credentialUnavailable(variable: String)
  /// The row fronts providers and the dispatch named one it does not front.
  case providerNotFronted(String)
  /// The dispatch named a provider and the configuration has no such row.
  case unknownProvider(String)
}
