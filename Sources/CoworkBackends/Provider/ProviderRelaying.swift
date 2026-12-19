import CoworkConfig
import Foundation

/// One `provider/model` dispatch, whole: one chat request to the provider's
/// configured base URL, and what cowork made of the one answer.
///
/// It throws only where the request never went out — a credential that does
/// not resolve, an endpoint that is not one, a body that cannot be carried —
/// or where cowork itself stopped the receive. Everything the wire established
/// comes back as an outcome, including a fault, so nothing cowork observed is
/// thrown away to fit an error case.
public protocol ProviderRelaying: Sendable {
  func perform(
    _ provider: any ProviderDescribing,
    model: String,
    task: String,
    standing: String?,
  ) async throws -> EndpointOutcome
}
