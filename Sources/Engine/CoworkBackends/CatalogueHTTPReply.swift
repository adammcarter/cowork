import Foundation

public struct CatalogueHTTPReply: Sendable {
  public let status: Int
  public let body: Data
  public init(status: Int, body: Data) {
    self.status = status
    self.body = body
  }
}
