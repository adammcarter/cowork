import CoworkContract
import CoworkRecords
import CryptoKit
import Foundation

struct LedgerContinuation: Codable {
  var profile = "nfd.fullfold.nfd/unicode-16.0.0"
  let version: Int
  let key: RecordKey
  let filter: Data

  static func fingerprint(_ filter: LedgerFilter) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try encoder.encode(filter)
  }

  func encode(secret: Data) throws -> String {
    let payload = try JSONEncoder().encode(self)
    let mac = HMAC<SHA256>.authenticationCode(for: payload, using: SymmetricKey(data: secret))
    return "keyset:" + payload.base64EncodedString() + "." + Data(mac).base64EncodedString()
  }

  static func decode(_ token: String, filter: LedgerFilter, secret: Data) throws -> RecordKey {
    guard token.utf8.count <= 16384,
          token.hasPrefix("keyset:") else { throw LedgerFailure.invalidOffset }
    let parts = token.dropFirst(7).split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 2, let payload = Data(base64Encoded: String(parts[0])),
          let mac = Data(base64Encoded: String(parts[1])),
          HMAC<SHA256>.isValidAuthenticationCode(
            mac,
            authenticating: payload,
            using: SymmetricKey(data: secret),
          )
    else { throw LedgerFailure.invalidOffset }
    let value = try JSONDecoder().decode(Self.self, from: payload)
    guard value.version == 1, value.profile == "nfd.fullfold.nfd/unicode-16.0.0",
          try value.filter == fingerprint(filter) else { throw LedgerFailure.invalidOffset }
    return value.key
  }
}
