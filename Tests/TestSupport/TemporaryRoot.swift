import Darwin
import Foundation

/// A directory made for one test and nothing else, under the user's temporary
/// directory and spelled the way the kernel spells it. Removed when the test is
/// done with it.
public final class TemporaryRoot: Sendable {
  public let url: URL

  public init() throws {
    var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
    let base = realpath(NSTemporaryDirectory(), &buffer) != nil
      ? String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
      : NSTemporaryDirectory()
    url = URL(fileURLWithPath: base, isDirectory: true)
      .appendingPathComponent("cowork-test-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  }

  deinit {
    try? FileManager.default.removeItem(at: url)
  }
}
