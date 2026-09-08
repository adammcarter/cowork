import CryptoKit
import Foundation

/// `BuildNaming` as the digest of the executable's OWN BYTES.
///
/// Two builds that differ by a single byte have different names, and the same
/// bytes always have the same name. Nothing about how a build was labelled can
/// make two different builds look alike, which is exactly what a version string
/// does and why one is not used here.
public struct ExecutableDigest: BuildNaming {
  /// What a file that cannot be read is called. It matches no other build, so
  /// it retires nothing and is admitted by nothing.
  public static let unknown = "unknown"

  public init() {}

  public func build(of executable: String) -> String {
    guard let handle = try? FileHandle(forReadingFrom: URL(filePath: executable)) else {
      return Self.unknown
    }
    defer { try? handle.close() }
    var digest = SHA256()
    // A megabyte at a time: a cowork binary is tens of megabytes and reading it
    // whole to name it would be the largest allocation the process ever makes.
    do {
      while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
        digest.update(data: chunk)
      }
    } catch { return Self.unknown }
    return digest.finalize().map { String(format: "%02x", $0) }.joined()
  }
}
