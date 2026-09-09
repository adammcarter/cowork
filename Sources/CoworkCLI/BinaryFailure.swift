import CoworkDaemon
import CoworkTransport

public struct BinaryFailure: Error, Equatable, CustomStringConvertible, Sendable {
  public let message: String
  public let status: Int32
  public init(message: String, status: Int32) {
    self.message = message
    self.status = status
  }

  public var description: String {
    message
  }

  public static func departure(_ value: Departure) -> BinaryFailure? {
    if case let .refused(message, status) = value {
      return BinaryFailure(
        message: message,
        status: status,
      )
    }
    return nil
  }
}
