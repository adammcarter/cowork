import CoworkConfig

/// Daemon services read only the supplied snapshot. No caller-selected workspace is executed.
public protocol BackendServing: Sendable {
  func models(_ configuration: any ConfigurationDescribing, backend: String?) async throws
    -> [BackendCatalogue]
  func prove(_ configuration: any ConfigurationDescribing, backend: String) async throws
    -> CapabilityProof
  /// One fresh bounded observation per named endpoint. Never throws: an endpoint
  /// that did not answer is a fact about the endpoint, and a listing that
  /// refused because one row was down would be worse than the row being down.
  func reachability(
    _ configuration: any ConfigurationDescribing,
    endpoints: [String],
  ) async -> [String: EndpointObservation]
}
