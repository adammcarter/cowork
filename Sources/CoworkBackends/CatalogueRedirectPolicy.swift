import Foundation

/// Foundation requires NSObject identity for its delegate. This bridge has no mutable state.
actor CatalogueRedirectPolicy: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
  ) async -> URLRequest? {
    nil
  }
}
