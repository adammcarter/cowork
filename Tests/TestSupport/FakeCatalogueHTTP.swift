import CoworkBackends
import Foundation

public actor FakeCatalogueHTTP: CatalogueHTTP {
  public private(set) var requests: [URLRequest] = []
  private let action: @Sendable (URLRequest) async throws -> CatalogueHTTPReply
  public init(action: @escaping @Sendable (URLRequest) async throws -> CatalogueHTTPReply = { _ in
    CatalogueHTTPReply(
      status: 200,
      body: Data("{\"data\":[]}".utf8),
    )
  }) {
    self.action = action
  }

  public func get(_ request: URLRequest, bytes: Int) async throws -> CatalogueHTTPReply {
    requests.append(request)
    return try await action(request)
  }
}
