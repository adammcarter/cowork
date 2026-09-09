//: @use-case:workers.isolation.isolation_refuses_untrusted_seeds
import CoworkConfig
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.isolation.isolation_refuses_untrusted_seeds")
struct IsolationRefusesUntrustedSeedsTests {
  @Test(arguments: ["symlink", "directory", "mode"])
  func refuses(_ kind: String) async throws {
    let root = try TemporaryRoot()
    let seed = root.url.appending(path: "seed")
    if kind == "directory" {
      try FileManager.default.createDirectory(at: seed, withIntermediateDirectories: false)
    } else if kind == "symlink" {
      try FileManager.default.createSymbolicLink(at: seed, withDestinationURL: root.url)
    } else {
      try Data("seed".utf8).write(to: seed)
      try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: seed.path)
    }
    var row = LaunchStage.minimalRow()
    row.isolation = Isolation(variable: "TEST_HOME", seed: seed.path)
    let stage = LaunchStage(row: row)
    do {
      let handle = try await stage.launch()
      _ = try await handle.settled()
      Issue.record("untrusted isolation seed accepted")
    } catch { #expect(String(describing: error).contains("isolation")) }
    #expect(await stage.spawner.specs.isEmpty)
  }

  @Test func `foreign owner is refused through metadata protocol`() throws {
    let root = try TemporaryRoot()
    let seed = root.url.appending(path: "seed")
    try Data("seed".utf8).write(to: seed)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: seed.path)
    #expect(throws: LaunchRefusal.invalidChoice("isolation.seed_untrusted")) {
      try IsolationSeed(seed.path, inspecting: ForeignFileStatus(at: seed.path))
    }
  }

  @Test func `acl is refused`() throws {
    let root = try TemporaryRoot()
    let seed = root.url.appending(path: "seed")
    try Data("seed".utf8).write(to: seed)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: seed.path)
    try FileACL.grantEveryone(seed.path)
    #expect(throws: LaunchRefusal.invalidChoice("isolation.seed_untrusted")) {
      try IsolationSeed(seed.path)
    }
  }
}

//: @use-case:end workers.isolation.isolation_refuses_untrusted_seeds
