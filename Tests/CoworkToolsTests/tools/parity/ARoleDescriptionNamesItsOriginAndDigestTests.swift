import CoworkConfig
import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkTools

/// A template the user installed and one that arrived with a cloned repository
/// look identical in a tool list unless the list says where each came from.
@Suite("tools.parity.a-role-description-names-its-origin-and-digest")
struct ARoleDescriptionNamesItsOriginAndDigestTests {
  // @use-case:tools.parity.a-role-description-names-its-origin-and-digest#unit-tests.the-description-carries-the-authors-words-then-the-origin-and-digest
  @Test func `the description carries the authors words, then the origin and digest`(
  ) throws {
    let served = try Self.served()
    let tool = try #require(roleTools([served.role], daemon: MemoryToolDaemon(), session: "s")
      .first)
    let description = try #require(tool.schema["description"].string)
    #expect(description.contains("Review a change"))
    #expect(description.contains(served.path))
    #expect(try description.contains(#require(served.role.digest)))
    #expect(served.role.digest?.hasPrefix("sha256:") == true)
  }

  // @use-case:end tools.parity.a-role-description-names-its-origin-and-digest#unit-tests.the-description-carries-the-authors-words-then-the-origin-and-digest

  // @use-case:tools.parity.a-role-description-names-its-origin-and-digest#unit-tests.the-launch-and-the-settled-record-name-the-role-its-origin-and-its-digest
  @Test func `the launch and the settled record name the role, its origin and its digest`(
  ) async throws {
    let served = try Self.served()
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.started(ToolsRig.record.id))
    let tool = try #require(roleTools([served.role], daemon: daemon, session: "s").first)
    #expect(await tool.call(arguments: [
      "brief": "the patch", "backend": "c", "workspace": .null, "intent": "review",
    ]).value["isError"] == false)
    guard case let .startCorrelated(_, launch, _) = await daemon.recordedAsks.first else {
      Issue.record("the role started nothing")
      return
    }
    let provenance = try #require(launch.role)
    #expect(provenance.name == "role_review")
    #expect(provenance.origin == served.path)
    #expect(provenance.digest == served.role.digest)

    let record = try launch.admittedRecord(
      backend: "c",
      configuration: BackendFixtures.config(),
    )
    #expect(record.launchFacts?.role == provenance)
    let fields = StatusAnswer.fields(record)
    #expect(fields["role"] == "role_review")
    #expect(fields["role-origin"] == .string(served.path))
    #expect(try fields["role-digest"] == .string(#require(served.role.digest)))
  }

  // @use-case:end tools.parity.a-role-description-names-its-origin-and-digest#unit-tests.the-launch-and-the-settled-record-name-the-role-its-origin-and-its-digest

  // @use-case:tools.parity.a-role-description-names-its-origin-and-digest#unit-tests.one-changed-byte-is-a-different-digest
  @Test func `one changed byte is a different digest`() throws {
    let first = try Self.served()
    let second = try Self.served(template: "Review {brief}!")
    #expect(first.role.digest != second.role.digest)
    #expect(try Self.served().role.digest == first.role.digest)
  }

  // @use-case:end tools.parity.a-role-description-names-its-origin-and-digest#unit-tests.one-changed-byte-is-a-different-digest

  // @use-case:tools.parity.a-role-description-names-its-origin-and-digest#unit-tests.a-template-from-no-file-discloses-neither-and-is-still-served
  @Test func `a template from no file discloses neither, and is still served`() throws {
    let role = try RoleTemplate.parse("""
    name = "review"
    description = "Review a change"
    [[slot]]
    name = "brief"
    description = "What to review"
    ---
    Review {brief}
    """, project: false)
    #expect(role.origin == nil)
    #expect(role.digest == nil)
    let tool = try #require(roleTools([role], daemon: MemoryToolDaemon(), session: "s").first)
    let description = try #require(tool.schema["description"].string)
    #expect(description.contains("Review a change"))
    #expect(!description.contains("sha256:"))
    #expect(!description.contains("Template read from"))
  }
  // @use-case:end tools.parity.a-role-description-names-its-origin-and-digest#unit-tests.a-template-from-no-file-discloses-neither-and-is-still-served
}

private extension ARoleDescriptionNamesItsOriginAndDigestTests {
  struct Served {
    let role: RoleTemplate
    let path: String
    private let root: TemporaryRoot
    init(role: RoleTemplate, path: String, root: TemporaryRoot) {
      self.role = role
      self.path = path
      self.root = root
    }
  }

  static func served(template: String = "Review {brief}") throws -> Served {
    let root = try TemporaryRoot()
    let directory = root.url.appending(path: "roles")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let path = directory.appending(path: "review.role").path
    try """
    name = "review"
    description = "Review a change"
    [[slot]]
    name = "brief"
    description = "What to review"
    ---
    \(template)
    """.write(toFile: path, atomically: true, encoding: .utf8)
    let snapshot = RoleFiles().read(directory: directory.path, project: false)
    let role = try #require(snapshot.roles.first)
    return Served(role: role, path: path, root: root)
  }
}
