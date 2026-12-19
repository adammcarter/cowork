import CoworkConfig
import CoworkContract
import CoworkFiles
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.followup.the-fingerprint-covers-the-executables-content")
struct TheFingerprintCoversTheExecutablesContentTests {
  // @use-case:conversations.followup.the-fingerprint-covers-the-executables-content#unit-tests.an-in-place-rewrite-at-an-unchanged-path-is-a-different-issuer
  @Test func `an in place rewrite at an unchanged path is a different issuer`() throws {
    let path = try Self.temporaryExecutable(holding: "#!/bin/sh\nexit 0\n")
    defer { try? FileManager.default.removeItem(atPath: path) }
    // The row is built twice, because a follow-up reads a FRESH configuration:
    // the digest is taken when the row is admitted, and an in-place rewrite is
    // only visible to a load that happened after it.
    let before = try Self.snapshot(Self.row(at: path))
    try Data("#!/bin/sh\nexit 7\n".utf8).write(to: URL(filePath: path))
    let after = try Self.snapshot(Self.row(at: path))
    #expect(before.digest != after.digest)
    let moved = before.differences(to: after)
    #expect(moved.map(\.field) == ["executable-digest"])
    #expect(moved.first?.before != moved.first?.after)
    #expect(moved.first?.before.hasPrefix("sha256:") == true)
  }

  // @use-case:end conversations.followup.the-fingerprint-covers-the-executables-content#unit-tests.an-in-place-rewrite-at-an-unchanged-path-is-a-different-issuer

  // @use-case:conversations.followup.the-fingerprint-covers-the-executables-content#unit-tests.one-field-at-a-time-is-refused-by-name
  @Test func `one field at a time is refused by name`() throws {
    let base = LaunchChoicesStage.row()
    for (field, moved) in Self.oneFieldMoves(from: base) {
      let before = try Self.snapshot(base)
      let after = try Self.snapshot(moved)
      #expect(before.digest != after.digest, "\(field) left the fingerprint unmoved")
      #expect(before.differences(to: after).map(\.field) == [field])
    }
  }

  // @use-case:end conversations.followup.the-fingerprint-covers-the-executables-content#unit-tests.one-field-at-a-time-is-refused-by-name

  // @use-case:conversations.followup.the-fingerprint-covers-the-executables-content#unit-tests.an-unmoved-row-is-an-exact-match
  @Test func `an unmoved row is an exact match`() throws {
    let row = LaunchChoicesStage.row()
    #expect(try Self.snapshot(row).digest == Self.snapshot(row).digest)
    #expect(try Self.snapshot(row).differences(to: Self.snapshot(row)).isEmpty)
  }

  // @use-case:end conversations.followup.the-fingerprint-covers-the-executables-content#unit-tests.an-unmoved-row-is-an-exact-match

  // @use-case:conversations.followup.the-fingerprint-covers-the-executables-content#unit-tests.an-unreadable-image-is-measured-rather-than-skipped
  @Test func `an unreadable image is measured rather than skipped`() throws {
    var row = LaunchChoicesStage.row()
    row.executable = "/no/such/program"
    let field = try #require(Self.snapshot(row).fields.first { $0.name == "executable-digest" })
    #expect(field.value == "unreadable")
  }

  // @use-case:end conversations.followup.the-fingerprint-covers-the-executables-content#unit-tests.an-unreadable-image-is-measured-rather-than-skipped

  // @use-case:conversations.followup.the-fingerprint-covers-the-executables-content#unit-tests.the-encoding-is-unambiguous
  @Test func `the encoding is unambiguous`() throws {
    var first = LaunchChoicesStage.row()
    first.args = ["a", "bc"]
    var second = LaunchChoicesStage.row()
    second.args = ["ab", "c"]
    #expect(try Self.snapshot(first).digest != Self.snapshot(second).digest)
  }
  // @use-case:end conversations.followup.the-fingerprint-covers-the-executables-content#unit-tests.the-encoding-is-unambiguous
}

private extension TheFingerprintCoversTheExecutablesContentTests {
  static func row(at path: String) -> CLI {
    var row = LaunchChoicesStage.row()
    row.executable = path
    return row
  }

  static func snapshot(_ row: CLI) throws -> BackendSnapshot {
    try backendFingerprinter().snapshot("c", in: LaunchChoicesStage(row: row).configuration)
  }

  /// One field moved, everything else byte-identical, named as the diff names it.
  static func oneFieldMoves(from base: CLI) -> [(String, CLI)] {
    var args = base
    args.args = ["-q", "{task}"]
    var delivery = base
    delivery.taskDelivery = .stdinRaw
    var environment = base
    environment.environment = ["MODE": "echo"]
    var models = base
    models.modelArgs = ["-m", "opencode/{model}"]
    var workspace = base
    workspace.workspaceArgs = ["--cd", "{workspace}"]
    var resume = base
    resume.resumeArgs = ["--continue", "{resume}"]
    var field = base
    field.continuationField = "conversation_id"
    return [
      ("args", args),
      ("task_delivery", delivery),
      ("env.MODE", environment),
      ("model_args", models),
      ("workspace_args", workspace),
      ("resume_args", resume),
      ("continuation_field", field),
    ]
  }

  static func temporaryExecutable(holding text: String) throws -> String {
    let directory = FileManager.default.temporaryDirectory
      .appending(path: "cowork-image-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let path = directory.appending(path: "agent").path
    try Data(text.utf8).write(to: URL(filePath: path))
    return path
  }
}
