import Darwin
import Foundation

/// A directory made for one test and nothing else, under the user's temporary
/// directory and spelled the way the kernel spells it. Removed when the test is
/// done with it.
public final class TemporaryRoot: Sendable {
  public let url: URL

  /// A configuration file path inside it. Everything a cowork owns hangs off
  /// this one path — the lock, the pid file and the socket — so a test that
  /// names it has a whole daemon's worth of places of its own.
  public var configuration: String {
    url.appending(path: "config.toml").path(percentEncoded: false)
  }

  public init() throws {
    // realpath(3) rather than Foundation's resolver: that one strips `/private`
    // from `/private/var`, which is the spelling a worker's own getcwd reports.
    var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
    let base = buffer.withUnsafeMutableBufferPointer { out in
      realpath(NSTemporaryDirectory(), out.baseAddress).flatMap { String(validatingCString: $0) }
    } ?? NSTemporaryDirectory()
    url = URL(fileURLWithPath: base, isDirectory: true)
      .appendingPathComponent("cowork-test-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  }

  deinit {
    try? FileManager.default.removeItem(at: url)
  }
}
