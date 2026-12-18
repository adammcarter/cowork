import CoworkTransport
import Foundation

/// SAID TO A SERVED SESSION when its daemon is stopped on purpose, before the
/// connection closes.
///
/// Shaped as a notification, a method and its params with no request to
/// answer, so a session tells it from an answer by its method alone. A session
/// that hears it knows the end that follows is a stop and not a crash, and
/// brings a daemon back only when it is next asked for something.
public struct LeavingNotice: Codable, Sendable, Equatable {
  public static let method = "notifications/cowork/leaving"

  private enum CodingKeys: String, CodingKey {
    case jsonrpc
    case method
    case params
  }

  private enum ParamsKeys: String, CodingKey {
    case reason
  }

  /// Why, in the daemon's words.
  public let reason: String

  public init(reason: String) {
    self.reason = reason
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    guard try container.decode(String.self, forKey: .method) == Self.method else {
      throw DecodingError.dataCorruptedError(
        forKey: .method,
        in: container,
        debugDescription: "not a leaving notice",
      )
    }
    let params = try container.nestedContainer(keyedBy: ParamsKeys.self, forKey: .params)
    reason = try params.decode(String.self, forKey: .reason)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode("2.0", forKey: .jsonrpc)
    try container.encode(Self.method, forKey: .method)
    var params = container.nestedContainer(keyedBy: ParamsKeys.self, forKey: .params)
    try params.encode(reason, forKey: .reason)
  }
}
