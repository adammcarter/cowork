import Foundation

/// Returns at most `bytes` body bytes, refusing redirects and cancelling on task cancellation.
public protocol CatalogueHTTP: Sendable {
  func get(_ request: URLRequest, bytes: Int) async throws -> CatalogueHTTPReply
}
