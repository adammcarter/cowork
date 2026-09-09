import CoworkConfig

/// Daemon services read only the supplied snapshot. No caller-selected workspace is executed.
public protocol BackendServing: Sendable {
  func models(_ configuration: any ConfigurationDescribing, backend: String?) async throws
    -> [BackendCatalogue]
  func prove(_ configuration: any ConfigurationDescribing, backend: String) async throws
    -> CapabilityProof
}
