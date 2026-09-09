import Foundation

public func catalogueHTTP() -> any CatalogueHTTP {
  URLCatalogueHTTP()
}

struct URLCatalogueHTTP: CatalogueHTTP {
  func get(_ request: URLRequest, bytes: Int) async throws -> CatalogueHTTPReply {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForResource = request.timeoutInterval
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
      guard let response = response as? HTTPURLResponse else { throw BackendFailure.noAnswer }
      guard (200 ..< 300).contains(response.statusCode) else {
        return CatalogueHTTPReply(status: response.statusCode, body: Data())
      }
      guard response.expectedContentLength <= bytes else { throw BackendFailure.responseTooLarge }
      var body = Data()
      for try await byte in stream {
        try Task.checkCancellation()
        guard body.count < bytes else { throw BackendFailure.responseTooLarge }
        body.append(byte)
      }
      return CatalogueHTTPReply(status: response.statusCode, body: body)
    } catch let failure as BackendFailure { throw failure } catch is CancellationError {
      throw BackendFailure.cancelled
    } catch let error as URLError
      where error
      .code == .timedOut { throw BackendFailure.timeout } catch { throw BackendFailure.noAnswer }
  }
}
