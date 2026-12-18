import CoworkConfig
import Foundation
import Testing
import TestSupport

@Suite("config.surface2.duplicate-roles")
struct DuplicateRolesTests {
  // @use-case:config.surface2.duplicate-roles#unit-tests.independent-groups
  @Test(.soak) func `independent groups`() throws {
    let root = try TemporaryRoot()
    for group in 0 ..< 50 {
      for member in 0 ..< 3 {
        _ = try RoleFixture.write("group_\(group)", in: root.url, file: "\(group)-\(member)")
      }
    }
    _ = try RoleFixture.write("sound", in: root.url)
    let snapshot = RoleFiles().read(directory: root.url.path, project: false)
    #expect(snapshot.roles.map(\.toolName) == ["role_sound"])
    #expect(snapshot.warnings.count == 150)
    #expect(snapshot.warnings.allSatisfy { $0.contains("role.duplicate") })
  }

  // @use-case:end config.surface2.duplicate-roles#unit-tests.independent-groups

  // @use-case:config.surface2.duplicate-roles#unit-tests.every-member
  @Test(arguments: [2, 3, 30])
  func `every member`(_ count: Int) throws {
    let root = try TemporaryRoot()
    for index in 0 ..< count {
      _ = try RoleFixture.write("duplicate", in: root.url, file: "file-\(index)")
    }
    _ = try RoleFixture.write("sound", in: root.url)
    let snapshot = RoleFiles().read(directory: root.url.path, project: false)
    #expect(snapshot.roles.map(\.toolName) == ["role_sound"])
    #expect(snapshot.warnings.count == count)
    #expect(snapshot.warnings.allSatisfy { $0.contains("role.duplicate") })
  }
  // @use-case:end config.surface2.duplicate-roles#unit-tests.every-member
}
