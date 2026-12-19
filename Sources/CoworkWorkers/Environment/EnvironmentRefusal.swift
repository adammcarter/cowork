import CoworkConfig

/// Why an environment cannot be built for a dispatch.
public enum EnvironmentRefusal: Error, Equatable, Sendable {
  /// The row names a credential and the launcher's environment has no value
  /// for it. Said by variable, never by value.
  case credentialUnavailable(variable: String)
  /// A source refused the lookup; it must never fall through to another source.
  case credentialSource(CredentialSourceFault)
  /// Protected destinations are refused even when a caller bypasses loading.
  case protectedVariable(variable: String)
  /// Environment keys must be bare ASCII upper-snake identifiers.
  case invalidVariable(variable: String)
  /// The row fronts providers and the dispatch named one it does not front.
  case providerNotFronted(String)
  /// The dispatch named a provider and the configuration has no such row.
  case unknownProvider(String)
}
