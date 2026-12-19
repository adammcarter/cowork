import CoworkContract
import CryptoKit
import Foundation

public extension BackendSnapshot {
  // @use-case:files.snapshots.a-fingerprint-cannot-be-read-back#code
  /// The one string an acknowledgement names this issuer by.
  ///
  /// A digest over a typed, length-delimited encoding rather than the fields'
  /// own text: a fingerprint travels into a caller's logs, and one that could be
  /// read back would be a disclosure channel for the commitments that exist
  /// precisely so nothing is disclosed.
  var digest: String {
    var canonical = Array("cw-backend-snapshot-v1\n".utf8)
    canonical += Array("fields|L\(fields.count)\n".utf8)
    for field in fields {
      // `name|V<count>:<bytes>`, the count in canonical decimal, so no byte a
      // value carries can masquerade as structure and no two different field
      // sets can encode the same way.
      canonical += Array("\(field.name)|V\(field.value.utf8.count):".utf8)
      canonical += Array(field.value.utf8)
      canonical.append(0x0A)
    }
    return "cw-fp-" + SHA256.hash(data: Data(canonical)).map { String(format: "%02x", $0) }.joined()
  }
  // @use-case:end files.snapshots.a-fingerprint-cannot-be-read-back#code
}
