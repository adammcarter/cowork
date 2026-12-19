import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// What is true of the file store alone: the disk. Everything both adopters
/// share is in the contract suite.
@Suite("records.store.the-disk-is-never-half-written-and-never-over-read")
struct TheDiskIsNeverHalfWrittenAndNeverOverReadTests {
  // @use-case:records.store.the-disk-is-never-half-written-and-never-over-read#unit-tests.a-directory-whose-name-is-not-an-id-is-not-a-record
  @Test func `a directory whose name is not an id is not a record`() async throws {
    let (store, root) = try fresh()
    defer { withExtendedLifetime(root) {} }
    let stray = root.url.appendingPathComponent("dispatches/not-an-id", isDirectory: true)
    try FileManager.default.createDirectory(
      at: stray,
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700],
    )
    try Data("{}".utf8).write(to: stray.appendingPathComponent("record.json"))
    try await store.create(Self.record(seed: 8))
    #expect(try await store.list().count == 1)
  }

  // @use-case:end records.store.the-disk-is-never-half-written-and-never-over-read#unit-tests.a-directory-whose-name-is-not-an-id-is-not-a-record

  // @use-case:records.store.the-disk-is-never-half-written-and-never-over-read#unit-tests.a-record-whose-bytes-are-not-a-record-is-refused-by-name-not-read-as-empty
  @Test func `a record whose bytes are not a record is refused by name, not read as empty`(
  ) async throws {
    let (store, root) = try fresh()
    defer { withExtendedLifetime(root) {} }
    let record = Self.record(seed: 9)
    try await store.create(record)
    try Data("{ not json".utf8).write(
      to: root.url.appendingPathComponent("dispatches/\(record.id.value)/record.json"),
    )
    await #expect(throws: RecordStoreFailure.self) { try await store.read(record.id) }
  }

  // @use-case:end records.store.the-disk-is-never-half-written-and-never-over-read#unit-tests.a-record-whose-bytes-are-not-a-record-is-refused-by-name-not-read-as-empty

  // @use-case:records.store.the-disk-is-never-half-written-and-never-over-read#unit-tests.a-write-leaves-no-temporary-file-behind
  @Test func `a write leaves no temporary file behind`() async throws {
    let (store, root) = try fresh()
    defer { withExtendedLifetime(root) {} }
    let record = Self.record(seed: 10)
    try await store.create(record)
    try await store.end(record.id, with: Self.ending)
    let names = try FileManager.default.contentsOfDirectory(
      atPath: root.url.appendingPathComponent("dispatches/\(record.id.value)").path,
    )
    #expect(names.sorted() == ["order.json", "record.json"])
  }

  // @use-case:end records.store.the-disk-is-never-half-written-and-never-over-read#unit-tests.a-write-leaves-no-temporary-file-behind

  // @use-case:records.store.the-disk-is-never-half-written-and-never-over-read#unit-tests.the-file-is-readable-json-with-stable-keys-and-iso-dates
  @Test func `the file is readable JSON with stable keys and iso dates`() async throws {
    let (store, root) = try fresh()
    defer { withExtendedLifetime(root) {} }
    let record = Self.record(seed: 11)
    try await store.create(record)
    let text = try String(
      contentsOf: root.url.appendingPathComponent("dispatches/\(record.id.value)/record.json"),
      encoding: .utf8,
    )
    #expect(text.contains("\"backend\" : \"claude/opus\""))
    #expect(text.contains("\"startedAt\" : \"2024-08-30T"))
    #expect(!text.contains("ending"), "an unwritten ending is absent, not null")
  }
  // @use-case:end records.store.the-disk-is-never-half-written-and-never-over-read#unit-tests.the-file-is-readable-json-with-stable-keys-and-iso-dates
}

// MARK: - Helpers

private extension TheDiskIsNeverHalfWrittenAndNeverOverReadTests {
  static let ending = Ending(
    state: .succeeded,
    at: Date(timeIntervalSince1970: 1_725_000_100),
    exitStatus: 0,
  )

  static func record(seed: UInt64) -> Record {
    var random = SeededGenerator(seed: seed)
    return Record(
      id: DispatchID(minting: &random, at: seed),
      backend: "claude/opus",
      intent: "Prove the store",
      origin: Origin(session: "s_1", host: "claude"),
      startedAt: Date(timeIntervalSince1970: 1_725_000_000 + Double(seed)),
    )
  }

  func fresh() throws -> (FileRecordStore, TemporaryRoot) {
    let root = try TemporaryRoot()
    return (FileRecordStore(root: root.url), root)
  }
}
