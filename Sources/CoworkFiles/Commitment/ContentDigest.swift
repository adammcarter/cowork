import CryptoKit
import Foundation

/// A digest of bytes already in hand.
///
/// Separate from `ExecutableImage`, which opens a path and reads it: this one
/// names content somebody else has read, so the digest describes exactly the
/// bytes that were parsed rather than whatever is at the path a moment later.
public enum ContentDigest {
  public static func of(_ bytes: Data) -> String {
    "sha256:" + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
  }
}
