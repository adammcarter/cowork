import CoworkConfig
import CoworkContract
import CoworkFiles
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon

@Suite("backends.snapshot.a-server-says-whether-its-snapshot-is-still-on-disk")
struct AServerSaysWhetherItsSnapshotIsStillOnDiskTests {
  // @use-case:backends.snapshot.a-server-says-whether-its-snapshot-is-still-on-disk#unit-tests.an-untouched-file-reads-unchanged-beside-the-revision-that-quotes-it
  @Test func `an untouched file reads unchanged, beside the revision that quotes it`()
    async throws
  {
    let rig = try await BackendListingRig.open(configuration: Self.snapshot())
    let listing = try await rig.list()
    #expect(listing.snapshotOnDisk == SnapshotOnDisk.unchanged.rawValue)
    #expect(listing.rows.first?.snapshotRevision?.isEmpty == false)
    await rig.close()
  }

  // @use-case:end backends.snapshot.a-server-says-whether-its-snapshot-is-still-on-disk#unit-tests.an-untouched-file-reads-unchanged-beside-the-revision-that-quotes-it

  // @use-case:backends.snapshot.a-server-says-whether-its-snapshot-is-still-on-disk#unit-tests.an-edit-under-the-running-server-reads-changed-and-the-revision-does-not-move
  @Test func `an edit under the running server reads changed, and the revision does not move`()
    async throws
  {
    let rig = try await BackendListingRig.open(configuration: Self.snapshot())
    let before = try await rig.list()
    await rig.stage.configuration.edit(to: "bytes-after-the-edit")
    let after = try await rig.list()
    #expect(before.snapshotOnDisk == SnapshotOnDisk.unchanged.rawValue)
    #expect(after.snapshotOnDisk == SnapshotOnDisk.changed.rawValue)
    // The server DETECTED and SAID. Replacing a snapshot other sessions are
    // running under is a different decision, taken when one attaches.
    #expect(before.rows.map(\.snapshotRevision) == after.rows.map(\.snapshotRevision))
    await rig.close()
  }

  // @use-case:end backends.snapshot.a-server-says-whether-its-snapshot-is-still-on-disk#unit-tests.an-edit-under-the-running-server-reads-changed-and-the-revision-does-not-move

  // @use-case:backends.snapshot.a-server-says-whether-its-snapshot-is-still-on-disk#unit-tests.a-file-that-cannot-be-read-to-compare-reads-unknown-never-unchanged
  @Test func `a file that cannot be read to compare reads unknown, never unchanged`()
    async throws
  {
    let rig = try await BackendListingRig.open(configuration: Self.snapshot())
    await rig.stage.configuration.edit(to: nil)
    let listing = try await rig.list()
    #expect(listing.snapshotOnDisk == SnapshotOnDisk.unknown.rawValue)
    await rig.close()
  }

  // @use-case:end backends.snapshot.a-server-says-whether-its-snapshot-is-still-on-disk#unit-tests.a-file-that-cannot-be-read-to-compare-reads-unknown-never-unchanged

  // @use-case:backends.snapshot.a-server-says-whether-its-snapshot-is-still-on-disk#unit-tests.byte-identical-content-reads-unchanged-because-the-answer-is-about-content
  @Test func `byte-identical content reads unchanged, because the answer is about content`()
    async throws
  {
    let root = try TemporaryRoot()
    let path = root.url.appending(path: "config.toml").path(percentEncoded: false)
    try Self.text.write(toFile: path, atomically: true, encoding: .utf8)
    let held = LastGood(reading: ConfigurationFile(at: path))
    try await held.establish()
    #expect(await held.stillOnDisk().state == .unchanged)
    // Rewritten, so every piece of filesystem bookkeeping about it has moved —
    // and nothing a reader cares about has.
    try FileManager.default.removeItem(atPath: path)
    try Self.text.write(toFile: path, atomically: true, encoding: .utf8)
    #expect(await held.stillOnDisk().state == .unchanged)
  }

  // @use-case:end backends.snapshot.a-server-says-whether-its-snapshot-is-still-on-disk#unit-tests.byte-identical-content-reads-unchanged-because-the-answer-is-about-content

  // @use-case:backends.snapshot.a-server-says-whether-its-snapshot-is-still-on-disk#unit-tests.a-real-edit-to-a-real-file-reads-changed
  @Test func `a real edit to a real file reads changed`() async throws {
    let root = try TemporaryRoot()
    let path = root.url.appending(path: "config.toml").path(percentEncoded: false)
    try Self.text.write(toFile: path, atomically: true, encoding: .utf8)
    let held = LastGood(reading: ConfigurationFile(at: path))
    try await held.establish()
    try (Self.text + "\n[cli.other]\nexecutable = \"/bin/sh\"\nargs = [\"{task}\"]\n")
      .write(toFile: path, atomically: true, encoding: .utf8)
    #expect(await held.stillOnDisk().state == .changed)
    // Removed entirely: a check that could not be made is not a passing check.
    try FileManager.default.removeItem(atPath: path)
    #expect(await held.stillOnDisk().state == .unknown)
  }
  // @use-case:end backends.snapshot.a-server-says-whether-its-snapshot-is-still-on-disk#unit-tests.a-real-edit-to-a-real-file-reads-changed
}

private extension AServerSaysWhetherItsSnapshotIsStillOnDiskTests {
  static let text = """
  schema = 1

  [cli.c]
  executable = "/bin/sh"
  args = ["{task}"]
  task_delivery = "argv"
  output = "raw"
  verdict = "exit_code"
  approval = "auto"

  """

  static func snapshot() -> any ConfigurationDescribing {
    Configuration(
      schemaVersion: 1,
      general: General(attachment: .detached),
      clis: ["c": LaunchStage.minimalRow()],
    )
  }
}
