import CryptoKit
import Darwin
import Foundation

/// The bytes behind a pathname, and how a configured spelling reaches one.
///
/// Freezing a PATHNAME says nothing about the FILE at it: a package upgrade, a
/// retargeted symlink or a plain overwrite puts a different program under a
/// name somebody reviewed, and every path-level check still passes. So the
/// snapshot records a digest of the bytes it admitted, and the launch reads
/// them again.
///
/// **What this establishes, and what it does not.** The digest is taken through
/// ONE descriptor opened here, so no rename or replacement underneath the path
/// can put a different file between the open and the read. It does not close
/// the window between this read and the kernel's own resolution at the spawn;
/// closing that needs the image to be executed BY DESCRIPTOR, which is a change
/// to every launch rather than to this rule. What is bought here is every
/// second between loading the configuration and dispatching — which for a
/// resident daemon is hours — and same-uid sabotage in the microseconds after
/// it is outside the trust boundary this build claims.
public enum ExecutableImage {
  /// A digest of the file's content, or `nil` when there is nothing to read.
  ///
  /// `nil` rather than a sentinel, because absence is not a measurement: a row
  /// whose path holds nothing when the snapshot looks is still an admitted row,
  /// and giving it a baseline it never had would refuse it the moment somebody
  /// installs the program it names.
  public static func digest(of path: String) -> String? {
    let descriptor = open(expandingHome(path), O_RDONLY | O_CLOEXEC)
    guard descriptor >= 0 else { return nil }
    defer { close(descriptor) }

    var hasher = SHA256()
    // A megabyte at a time: an agent binary is tens of megabytes, and reading
    // one whole to name it would be the largest allocation this process makes.
    var buffer = [UInt8](repeating: 0, count: 1 << 20)
    while true {
      let got = buffer.withUnsafeMutableBytes {
        Darwin.read(descriptor, $0.baseAddress, $0.count)
      }
      if got < 0 {
        // A signal delivered mid-read is not an answer about the image.
        if errno == EINTR {
          continue
        }
        return nil
      }
      if got == 0 {
        break
      }
      hasher.update(data: Data(buffer[0 ..< got]))
    }
    return "sha256:" + hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }

  /// `~` at the start means the current account's home, and nothing else is
  /// expanded — `~someone/bin/agent` is another account's home, which cowork
  /// does not resolve.
  public static func expandingHome(_ path: String) -> String {
    guard path == "~" || path.hasPrefix("~/") else { return path }
    return NSHomeDirectory() + path.dropFirst()
  }
}
