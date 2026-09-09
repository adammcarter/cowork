import Foundation

/// One bounded GET whose transport stop is PRESERVED rather than collapsed.
///
/// `CatalogueHTTP` answers a different question — it fetches a body it is going
/// to parse, so every way of not getting one is equally useless to it. A
/// reachability probe wants nothing from the body and everything from the way it
/// ended, so it gets its own boundary rather than widening that one.
public protocol EndpointProbing: Sendable {
  /// Never throws: a probe that did not arrive is an answer about the endpoint,
  /// not an error in the caller.
  func probe(_ request: URLRequest, within bound: Duration) async -> EndpointReach
}

public func endpointProbe() -> any EndpointProbing {
  URLEndpointProbe()
}
