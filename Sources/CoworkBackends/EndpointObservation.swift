import Foundation

/// ONE OBSERVATION OF ONE ENDPOINT, at one moment.
///
/// It is evidence and never advice: any HTTP response at all means the endpoint
/// is reachable, and the status is carried verbatim rather than judged — a 401
/// from a listener that is up is a different fact from a refused port, and
/// collapsing them into "not working" throws away the half a caller can act on.
///
/// Only what was observed appears. A row stopped before transport carries no
/// basis, no status and no observation time, because a probe that was not made
/// has nothing to timestamp.
public struct EndpointObservation: Codable, Equatable, Sendable {
  public let reachability: EndpointReachability
  /// Where it stopped: a transport stop, or why it was never attempted.
  public let stop: EndpointStop?
  /// Carried verbatim from the wire. Present only when something answered.
  public let status: Int?
  /// UTC, present only where a probe actually ran.
  public let observedAt: Date?
  /// Scheme, host and port. Never the path, query or fragment.
  public let endpoint: String?
  /// `env:NAME` for a credential that would not resolve. Never a value.
  public let credentialReference: String?

  public init(
    reachability: EndpointReachability,
    stop: EndpointStop? = nil,
    status: Int? = nil,
    observedAt: Date? = nil,
    endpoint: String? = nil,
    credentialReference: String? = nil,
  ) {
    self.reachability = reachability
    self.stop = stop
    self.status = status
    self.observedAt = observedAt
    self.endpoint = endpoint
    self.credentialReference = credentialReference
  }

  /// `live_probe` where something was actually sent, and nothing at all where it
  /// was not. A basis is a claim about how a fact was come by; inventing one for
  /// a row nobody contacted would be the lie this field exists to prevent.
  public var basis: String? {
    reachability == .notProbed ? nil : "live_probe"
  }
}
