import Foundation

public struct CatalogueHTTPReply: Sendable {
  public let status: Int
  public let body: Data
  /// The numbered code a transport fault carried, when the transfer did not
  /// settle. A status read from the headers of a body that was then cut is not
  /// a complete response, so this is read as well as the status rather than
  /// instead of it.
  public let fault: Int?
  public init(status: Int, body: Data, fault: Int? = nil) {
    self.status = status
    self.body = body
    self.fault = fault
  }
}
