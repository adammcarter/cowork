import Foundation
import Testing
@testable import CoworkCLI

@Suite("binary.paths.a-path-is-spelled-the-same-before-and-after-it-exists")
struct APathIsSpelledTheSameBeforeAndAfterItExistsTests {
  // @use-case:binary.paths.a-path-is-spelled-the-same-before-and-after-it-exists#unit-tests.made-later-reads-the-same
  @Test
  func `a records path reads the same before and after its folder is made`() throws {
    let root = try Self.privateRoot()
    defer { try? FileManager.default.removeItem(atPath: root) }
    let records = root + "/records"

    let before = try Self.records(records)
    try FileManager.default.createDirectory(atPath: records, withIntermediateDirectories: true)
    let after = try Self.records(records)

    #expect(before == records)
    #expect(after == records)
  }

  // @use-case:end binary.paths.a-path-is-spelled-the-same-before-and-after-it-exists#unit-tests.made-later-reads-the-same

  // @use-case:binary.paths.a-path-is-spelled-the-same-before-and-after-it-exists#unit-tests.dots-are-resolved-by-the-words
  @Test
  func `dots are resolved by the words alone`() throws {
    let root = try Self.privateRoot()
    defer { try? FileManager.default.removeItem(atPath: root) }
    try FileManager.default.createDirectory(atPath: root + "/b", withIntermediateDirectories: true)

    let paths = try BinaryPaths(
      config: "./a/../b/config.toml",
      records: "b/./records",
      environment: [:],
      home: "/home",
      directory: root,
    )

    #expect(paths.configuration == root + "/b/config.toml")
    #expect(paths.records == root + "/b/records")
  }
  // @use-case:end binary.paths.a-path-is-spelled-the-same-before-and-after-it-exists#unit-tests.dots-are-resolved-by-the-words
}

private extension APathIsSpelledTheSameBeforeAndAfterItExistsTests {
  /// A fresh folder named through `/private`, the prefix Foundation drops from
  /// a path that exists and keeps on one that does not.
  static func privateRoot() throws -> String {
    let made = FileManager.default.temporaryDirectory
      .appending(path: "cowork-paths-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
    var real = made.resolvingSymlinksInPath().path(percentEncoded: false)
    while real.hasSuffix("/") {
      real.removeLast()
    }
    return real.hasPrefix("/private/") ? real : "/private" + real
  }

  static func records(_ path: String) throws -> String {
    try BinaryPaths(
      config: nil,
      records: path,
      environment: [:],
      home: "/home",
      directory: "/",
    ).records
  }
}
