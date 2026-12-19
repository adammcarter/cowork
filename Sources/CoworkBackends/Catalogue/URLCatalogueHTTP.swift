import CoworkContract
import Foundation

/// The real catalogue client. `observing` is told as body bytes arrive; left
/// alone, nobody is.
public func catalogueHTTP(observing: (any CatalogueBodyObserving)? = nil) -> any CatalogueHTTP {
  URLCatalogueHTTP(observing: observing)
}

struct URLCatalogueHTTP: CatalogueHTTP {
  var observing: (any CatalogueBodyObserving)?

  func get(_ request: URLRequest, bytes: Int) async throws -> CatalogueHTTPReply {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForResource = request.timeoutInterval
    configuration.httpCookieStorage = nil
    configuration.urlCache = nil
    configuration.urlCredentialStorage = nil
    let session = URLSession(configuration: configuration)
    defer { session.invalidateAndCancel() }
    /// What had been established when a fault landed. Kept outside the `do` so
    /// the recovery can answer with it rather than with "nothing arrived".
    var status: Int?
    var body = Data()
    do {
      let (stream, response) = try await session.bytes(
        for: request,
        delegate: CatalogueRedirectPolicy(),
      )
      guard let response = response as? HTTPURLResponse else { throw BackendFailure.noAnswer }
      status = response.statusCode
      guard (200 ..< 300).contains(response.statusCode) else {
        return CatalogueHTTPReply(status: response.statusCode, body: Data())
      }
      guard response.expectedContentLength <= bytes else { throw BackendFailure.responseTooLarge }
      for try await byte in stream {
        try Task.checkCancellation()
        guard body.count < bytes else { throw BackendFailure.responseTooLarge }
        body.append(byte)
        observing?.received(body.count)
      }
      return CatalogueHTTPReply(status: response.statusCode, body: body)
    } catch let failure as BackendFailure { throw failure
    } catch is CancellationError { throw BackendFailure.cancelled
    } catch let error as URLError where error.code == .timedOut { throw BackendFailure.timeout
    } catch {
      // Whatever DID arrive is retained. A fault does not establish that no
      // response was observed, and discarding a status line and half a body to
      // fit one error case is throwing away the only evidence a caller has
      // about what the provider was in the middle of saying.
      guard let status else { throw BackendFailure.noAnswer }
      return CatalogueHTTPReply(status: status, body: body, fault: (error as NSError).code)
    }
  }
}
