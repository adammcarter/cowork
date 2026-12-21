import CoreFoundation
import Foundation

/// Strict JSON integer identities and bounded LF framing shared by reviewed drivers.
enum SessionWire {
  static let bound = 1 << 20

  static func integer(_ value: Any?) -> Int? {
    guard let number = value as? NSNumber,
          CFGetTypeID(number) != CFBooleanGetTypeID(),
          let integer = Int(number.stringValue) else { return nil }
    return integer
  }

  /// A request id cowork can echo: a string, an integer or null.
  static func isIdentity(_ value: Any) -> Bool {
    value is String || value is NSNull || integer(value) != nil
  }

  /// Refuses what JSON cannot express, which the serializer raises on rather than throws.
  static func bytes(_ object: [String: Any]) throws -> Data {
    guard JSONSerialization.isValidJSONObject(object) else {
      throw SessionDriverFailure.invalidFrame
    }
    var bytes = try JSONSerialization.data(
      withJSONObject: object,
      options: [
        .sortedKeys,
        .withoutEscapingSlashes,
      ],
    )
    guard bytes.count <= bound else { throw SessionDriverFailure.frameOversized }
    bytes.append(10)
    return bytes
  }

  static func request(_ method: String, id: Int, params: [String: Any]) throws -> Data {
    try bytes([
      "jsonrpc": "2.0",
      "id": id,
      "method": method,
      "params": params,
    ])
  }
}
