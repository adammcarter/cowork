import CoworkConfig
import Foundation
import Testing
import TestSupport

@Suite("tools.rendering.no-failure-detail-reaches-the-client")
struct NoFailureDetailReachesTheClientTests {
  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-role-file-refused-for-a-reason-of-its-own-is-named-by-a-fixed-word
  @Test
  func `a role file refused for a reason of its own is named by a fixed word`() throws {
    let root = try TemporaryRoot()
    _ = try RoleFixture.write("broken", in: root.url)

    let snapshot = RoleFiles(inspecting: Self.refusing).read(
      directory: root.url.path,
      project: false,
    )

    #expect(snapshot.roles.isEmpty)
    #expect(snapshot.warnings == ["role.file_refused: broken.role: role.unreadable"])
    #expect(!snapshot.warnings.joined().contains(Self.hostile))
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-role-file-refused-for-a-reason-of-its-own-is-named-by-a-fixed-word
}

private extension NoFailureDetailReachesTheClientTests {
  static let hostile = "/Users/someone/.cowork/roles: \u{1B}[2Jdenied"

  /// A status read that fails with an error no role code knows.
  static var refusing: MockRefusingFileStatus {
    MockRefusingFileStatus(throwing: HostileError(description: hostile))
  }

  struct HostileError: Error, CustomStringConvertible {
    let description: String
  }
}
