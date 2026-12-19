import CryptoKit
import Foundation

/// A keyed digest of a configured value, under a key nothing writes down.
///
/// `HMAC<SHA256>` rather than a plain hash, because an unkeyed digest of a
/// low-entropy value is the value: anyone holding the record could enumerate
/// candidates until one matched. With a key that lives outside the record, the
/// commitment decides equality for whoever holds the key and says nothing to
/// anyone else.
public struct KeyedCommitment: ValueCommitting {
  /// The key every commitment falls back to when no records root answers.
  ///
  /// Minted once per process, so two fingerprints taken here agree with each
  /// other — a per-CALL key would make every comparison a rotation. It is not
  /// a substitute for the root's own key: a value committed under it is
  /// comparable only inside this process, which is exactly the scope of a
  /// caller that has no records root to keep one in.
  public static let processWide = KeyedCommitment(key: freshKey())

  private let key: Data

  public init(key: Data) {
    self.key = key
  }

  // @use-case:files.commitment.a-value-is-comparable-without-being-written-down#code
  public func commitment(to value: String?, named name: String) -> String {
    guard let value else { return "absent" }
    var message = Array("cw-commitment-v1|".utf8)
    message += Array("\(name.utf8.count):".utf8)
    message += Array(name.utf8)
    message += Array("|\(value.utf8.count):".utf8)
    message += Array(value.utf8)
    let code = HMAC<SHA256>.authenticationCode(
      for: Data(message),
      using: SymmetricKey(data: key),
    )
    return "committed:" + code.map { String(format: "%02x", $0) }.joined()
  }

  // @use-case:end files.commitment.a-value-is-comparable-without-being-written-down#code

  public static func freshKey() -> Data {
    SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
  }
}
