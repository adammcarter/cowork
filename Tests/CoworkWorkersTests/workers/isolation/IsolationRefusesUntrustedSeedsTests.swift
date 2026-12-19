import CoworkConfig
import CoworkContract
import CoworkFiles
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.isolation.isolation-refuses-untrusted-seeds")
struct IsolationRefusesUntrustedSeedsTests {
  // @use-case:workers.isolation.isolation-refuses-untrusted-seeds#unit-tests.inherited-homes-require-their-original-private-identity
  @Test(arguments: [
    "missing",
    "replaced",
    "symlink",
    "device",
    "outside",
    "mode",
    "acl",
    "foreign",
  ])
  func `inherited homes require their original private identity`(_ kind: String) async throws {
    let root = try TemporaryRoot()
    let records = FileRecordStore(root: root.url)
    let stage = LaunchStage()
    try await records.create(stage.request().admittedRecord(
      backend: "c", configuration: MockScriptedConfiguration.oneRow(LaunchStage.minimalRow()),
    ))
    let homes = FileIsolatedHomes(root: root.url)
    _ = try await homes.prepare(Isolation(variable: "TEST_HOME", seed: ""), for: stage.id)
    let home = try #require(await homes.lease(for: stage.id))
    let inherited = try damaged(home, kind: kind, root: root.url)
    let recovering = try FileIsolatedHomes(
      root: root.url,
      inspecting: kind == "foreign"
        ? MockForeignFileStatus(at: home.path) : KernelFileStatus(),
    )
    await #expect(throws: (any Error).self) {
      try await recovering.inherit(inherited, for: RecordStage.mint(seed: 2))
    }
    await #expect(throws: (any Error).self) { try await recovering.reclaim(inherited) }
  }

  // @use-case:end workers.isolation.isolation-refuses-untrusted-seeds#unit-tests.inherited-homes-require-their-original-private-identity

  // @use-case:workers.isolation.isolation-refuses-untrusted-seeds#unit-tests.refuses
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

  // @use-case:end workers.isolation.isolation-refuses-untrusted-seeds#unit-tests.refuses

  // @use-case:workers.isolation.isolation-refuses-untrusted-seeds#unit-tests.foreign-owner-is-refused-through-metadata-protocol
  @Test func `foreign owner is refused through metadata protocol`() throws {
    let root = try TemporaryRoot()
    let seed = root.url.appending(path: "seed")
    try Data("seed".utf8).write(to: seed)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: seed.path)
    #expect(throws: LaunchRefusal.choice(.isolation(.seedUntrusted))) {
      try IsolationSeed(seed.path, inspecting: MockForeignFileStatus(at: seed.path))
    }
  }

  // @use-case:end workers.isolation.isolation-refuses-untrusted-seeds#unit-tests.foreign-owner-is-refused-through-metadata-protocol

  // @use-case:workers.isolation.isolation-refuses-untrusted-seeds#unit-tests.acl-is-refused
  @Test func `acl is refused`() throws {
    let root = try TemporaryRoot()
    let seed = root.url.appending(path: "seed")
    try Data("seed".utf8).write(to: seed)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: seed.path)
    try FileACL.grantEveryone(seed.path)
    #expect(throws: LaunchRefusal.choice(.isolation(.seedUntrusted))) {
      try IsolationSeed(seed.path)
    }
  }
  // @use-case:end workers.isolation.isolation-refuses-untrusted-seeds#unit-tests.acl-is-refused
}

private extension IsolationRefusesUntrustedSeedsTests {
  func damaged(_ home: IsolatedHomeLease, kind: String, root: URL) throws -> IsolatedHomeLease {
    var inherited = home
    switch kind {
    case "missing": try FileManager.default.removeItem(atPath: home.path)
    case "replaced", "symlink":
      try FileManager.default.moveItem(atPath: home.path, toPath: home.path + "-original")
      if kind == "replaced" {
        try FileManager.default.createDirectory(
          atPath: home.path,
          withIntermediateDirectories: false,
        )
      } else {
        try FileManager.default.createSymbolicLink(
          atPath: home.path,
          withDestinationPath: home.path + "-original",
        )
      }
    case "device": inherited = IsolatedHomeLease(
        path: home.path,
        device: home.device + 1,
        inode: home.inode,
      )
    case "outside": inherited = IsolatedHomeLease(
        path: root.path,
        device: home.device,
        inode: home.inode,
      )
    case "mode": try FileManager.default.setAttributes(
        [.posixPermissions: 0o755],
        ofItemAtPath: home.path,
      )
    case "acl": try FileACL.grantEveryone(home.path)
    default: break
    }
    return inherited
  }
}
