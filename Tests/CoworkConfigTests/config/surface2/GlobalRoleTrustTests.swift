import CoworkConfig
import Foundation
import Testing
import TestSupport

@Suite("config.surface2.global-role-trust")
struct GlobalRoleTrustTests {
  // @use-case:config.surface2.global-role-trust#unit-tests.many-independent-files
  @Test(.soak) func `many independent files`() throws {
    let root = try TemporaryRoot()
    for index in 0 ..< 100 {
      _ = try RoleFixture.write(
        "entry_\(index)",
        in: root.url,
        mode: index.isMultiple(of: 2) ? 0o644 : 0o666,
      )
    }
    let snapshot = RoleFiles().read(directory: root.url.path, project: false)
    #expect(snapshot.roles.count == 50)
    #expect(snapshot.warnings.count == 50)
    #expect(snapshot.warnings.allSatisfy { $0.contains("role.writable-by-another") })
  }

  // @use-case:end config.surface2.global-role-trust#unit-tests.many-independent-files

  // @use-case:config.surface2.global-role-trust#unit-tests.permissions
  @Test(arguments: [0o644, 0o664, 0o666])
  func permissions(_ mode: Int) throws {
    let root = try TemporaryRoot()
    let path = try RoleFixture.write("shared", in: root.url, mode: mode)
    _ = try RoleFixture.write("sound", in: root.url)
    let snapshot = RoleFiles().read(directory: root.url.path, project: false)
    #expect(snapshot.roles.count == (mode == 0o644 ? 2 : 1))
    if mode != 0o644 {
      #expect(snapshot.warnings.contains { $0.contains("role.writable-by-another") &&
          $0.contains(path.lastPathComponent) && $0.contains(String(format: "%04o", mode))
      })
    }
    #expect(RoleFiles().read(directory: root.url.path, project: true).roles.count == 2)
  }

  // @use-case:end config.surface2.global-role-trust#unit-tests.permissions

  // @use-case:config.surface2.global-role-trust#unit-tests.foreign-owner
  @Test func `foreign owner`() throws {
    let root = try TemporaryRoot()
    let path = try RoleFixture.write("foreign", in: root.url)
    _ = try RoleFixture.write("sound", in: root.url)
    let files = try RoleFiles(inspecting: MockForeignFileStatus(at: path.path))
    let snapshot = files.read(directory: root.url.path, project: false)
    #expect(snapshot.roles.map(\.toolName) == ["role_sound"])
    #expect(snapshot.warnings.contains { $0.contains("role.not-owned") })
    #expect(files.read(directory: root.url.path, project: true).roles.count == 2)
  }

  // @use-case:end config.surface2.global-role-trust#unit-tests.foreign-owner

  // @use-case:config.surface2.global-role-trust#unit-tests.links-and-directories
  @Test func `links and directories`() throws {
    let root = try TemporaryRoot()
    let path = try RoleFixture.write("sound", in: root.url)
    try FileManager.default.createSymbolicLink(
      at: root.url.appending(path: "link.role"),
      withDestinationURL: path,
    )
    try FileManager.default.createDirectory(
      at: root.url.appending(path: "directory.role"),
      withIntermediateDirectories: false,
    )
    let snapshot = RoleFiles().read(directory: root.url.path, project: false)
    #expect(snapshot.roles.count == 1)
    #expect(snapshot.warnings.count == 2)
  }
  // @use-case:end config.surface2.global-role-trust#unit-tests.links-and-directories
}
