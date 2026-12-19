import CoworkConfig
import CoworkContract
import CoworkTransport
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon

@Suite("backends.capabilities.a-reader-refused-row-still-gets-its-row")
struct AReaderRefusedRowStillGetsItsRowTests {
  // @use-case:backends.capabilities.a-reader-refused-row-still-gets-its-row#unit-tests.every-row-is-enumerated-while-the-file-on-disk-still-loads
  @Test func `every row is enumerated while the file on disk still loads`() async throws {
    let rig = try await open()
    let listing = try await rig.list()
    #expect(listing.rows.map(\.id).sorted() == ["absent", "present"])
    #expect(listing.snapshotOnDisk == SnapshotOnDisk.unchanged.rawValue)
    #expect(listing.configurationReason == nil)
    await rig.close()
  }

  // @use-case:end backends.capabilities.a-reader-refused-row-still-gets-its-row#unit-tests.every-row-is-enumerated-while-the-file-on-disk-still-loads

  // @use-case:backends.capabilities.a-reader-refused-row-still-gets-its-row#unit-tests.the-rows-still-come-back-once-the-reader-refuses-today-s-file
  @Test func `the rows still come back once the reader refuses today's file`() async throws {
    let listing = try await afterTheReaderRefuses()
    #expect(listing.rows.map(\.id).sorted() == ["absent", "present"])
  }

  // @use-case:end backends.capabilities.a-reader-refused-row-still-gets-its-row#unit-tests.the-rows-still-come-back-once-the-reader-refuses-today-s-file

  // @use-case:backends.capabilities.a-reader-refused-row-still-gets-its-row#unit-tests.the-reader-s-refusal-is-carried-as-its-word-and-its-sentence-goes-to-stderr
  @Test func `the reader's refusal is carried as its word, and its sentence goes to stderr`()
    async throws
  {
    let rig = try await refusing()
    let listing = try await rig.list()
    await rig.close()

    #expect(listing.configurationReason == "configuration.unloadable")
    #expect(listing.snapshotOnDisk == SnapshotOnDisk.changed.rawValue)
    let lines = await rig.stage.failures.lines
    #expect(lines.contains { $0.contains("configuration.unloadable") && $0.contains(Self.refusal) })
  }

  // @use-case:end backends.capabilities.a-reader-refused-row-still-gets-its-row#unit-tests.the-reader-s-refusal-is-carried-as-its-word-and-its-sentence-goes-to-stderr

  // @use-case:backends.capabilities.a-reader-refused-row-still-gets-its-row#unit-tests.a-refusal-never-rewrites-a-row-s-own-preflight
  @Test func `a refusal never rewrites a row's own preflight`() async throws {
    let listing = try await afterTheReaderRefuses()
    let present = try #require(listing.rows.first { $0.id == "present" })
    let absent = try #require(listing.rows.first { $0.id == "absent" })
    // Each row still states what a look at ITS pathname bought. A file that will
    // not load has replaced nothing, so it may not recolour rows it never
    // reached.
    #expect(present.launchPreflight == "candidate_by_metadata")
    #expect(absent.launchPreflight == "unavailable")
    #expect(present.configurationVerdict == "admitted")
  }

  // @use-case:end backends.capabilities.a-reader-refused-row-still-gets-its-row#unit-tests.a-refusal-never-rewrites-a-row-s-own-preflight

  // @use-case:backends.capabilities.a-reader-refused-row-still-gets-its-row#unit-tests.the-rows-keep-the-revision-of-the-snapshot-that-authorised-them
  @Test func `the rows keep the revision of the snapshot that authorised them`() async throws {
    let rig = try await refusing()
    let before = try await rig.list().rows.map(\.snapshotRevision)
    await rig.stage.configuration.edit(to: "different-bytes-again")
    let after = try await rig.list().rows.map(\.snapshotRevision)
    #expect(before == after)
    #expect(before.allSatisfy { $0?.isEmpty == false })
    await rig.close()
  }
  // @use-case:end backends.capabilities.a-reader-refused-row-still-gets-its-row#unit-tests.the-rows-keep-the-revision-of-the-snapshot-that-authorised-them
}

private extension AReaderRefusedRowStillGetsItsRowTests {
  static let refusal = "clis.present.args is halfway through being typed"

  static func snapshot() -> any ConfigurationDescribing {
    var present = LaunchStage.minimalRow()
    present.executable = "/bin/sh"
    var absent = LaunchStage.minimalRow()
    absent.executable = "/not/a/real/executable"
    return Configuration(
      schemaVersion: 1,
      general: General(attachment: .detached),
      clis: ["present": present, "absent": absent],
    )
  }

  func open() async throws -> BackendListingRig {
    try await BackendListingRig.open(configuration: Self.snapshot())
  }

  /// The daemon establishes a snapshot from a file that loads, and the session
  /// that then attaches finds a file the reader will not take. The session is
  /// served the last snapshot that loaded, which is the whole point — and this
  /// is what it must be told about it.
  func refusing() async throws -> BackendListingRig {
    try await BackendListingRig.open(
      configuration: Self.snapshot(),
      afterwards: .willNotLoad(Self.refusal),
    )
  }

  func afterTheReaderRefuses() async throws -> BackendsListing {
    let rig = try await refusing()
    let listing = try await rig.list()
    await rig.close()
    return listing
  }
}
