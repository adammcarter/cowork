import CoworkContract
import Foundation

/// The probe over URLSession. Reads the response head and stops: the body is not
/// wanted, and reading one is how a hostile endpoint gets to spend a caller's
/// time and memory on bytes nobody will look at.
///
/// Redirects are refused by the same delegate the catalogue uses, so a 302 is
/// carried verbatim and its `Location` host is never contacted.
struct URLEndpointProbe: EndpointProbing {
  func probe(_ request: URLRequest, within bound: Duration) async -> EndpointReach {
    let seconds = Double(bound.components.seconds)
      + Double(bound.components.attoseconds) / 1e18
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = seconds
    configuration.timeoutIntervalForResource = seconds
    configuration.httpCookieStorage = nil
    configuration.urlCache = nil
    configuration.urlCredentialStorage = nil
    let session = URLSession(configuration: configuration)
    defer { session.invalidateAndCancel() }
    do {
      let (stream, response) = try await session.bytes(
        for: request,
        delegate: CatalogueRedirectPolicy(),
      )
      // The head is the whole answer. Cancelling the stream stops the endpoint
      // from sending a body cowork would only have to bound and throw away.
      stream.task.cancel()
      guard let response = response as? HTTPURLResponse
      else { return .stopped(.transportFault) }
      return .answered(status: response.statusCode)
    } catch let error as URLError {
      return .stopped(URLEndpointProbe.stop(for: error.code))
    } catch {
      return .stopped(.transportFault)
    }
  }

  /// The five stops, from URLSession's own vocabulary. Anything outside the four
  /// named causes is a transport fault rather than a guess dressed as a cause.
  static func stop(for code: URLError.Code) -> EndpointStop {
    switch code {
    case .cannotConnectToHost: .connectionRefused
    case .timedOut: .timeout
    case .cannotFindHost, .dnsLookupFailed: .hostNotFound
    case .networkConnectionLost: .connectionLost
    default: .transportFault
    }
  }
}
