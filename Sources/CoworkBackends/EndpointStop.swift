/// WHERE A PROBE STOPPED. A closed set, so a caller can tell a refused port from
/// a hung one, and a row that was never tried from one that failed.
///
/// The first five are transport stops: something was attempted and did not
/// arrive. The last two are reasons a probe was not attempted at all — cowork
/// stopped before transport and contacted nothing.
public enum EndpointStop: String, Codable, Sendable, CaseIterable {
  case connectionRefused = "connection_refused"
  case timeout
  case hostNotFound = "host_not_found"
  case connectionLost = "connection_lost"
  case transportFault = "transport_fault"
  case credentialMissing = "credential_missing"
  case noModelsPath = "no_models_path"

  /// The five a probe that was actually attempted can end at.
  public static let transportStops: [EndpointStop] = [
    .connectionRefused, .timeout, .hostNotFound, .connectionLost, .transportFault,
  ]
}
