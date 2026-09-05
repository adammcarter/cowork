import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// What is true of the file store alone: the disk. Everything both adopters
/// share is in the contract suite.
struct FileRecordStoreTests {
  @Test func `a created record reads back equal, and is owner-only on disk`() async throws {
    let (store, root) = try fresh()
    defer { withExtendedLifetime(root) {} }
    let record = Self.record(seed: 1)
    try await store.create(record)
    #expect(try await store.read(record.id) == record)
    let path = root.url.appendingPathComponent("dispatches/\(record.id.value)/record.json").path
    let mode = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
    #expect(mode == 0o600)
    let dirMode = try FileManager.default.attributesOfItem(
      atPath: root.url.appendingPathComponent("dispatches/\(record.id.value)").path,
    )[.posixPermissions] as? Int
    #expect(dirMode == 0o700)
  }

  @Test func `a directory whose name is not an id is not a record`() async throws {
    let (store, root) = try fresh()
    defer { withExtendedLifetime(root) {} }
    let stray = root.url.appendingPathComponent("dispatches/not-an-id", isDirectory: true)
    try FileManager.default.createDirectory(at: stray, withIntermediateDirectories: true)
    try Data("{}".utf8).write(to: stray.appendingPathComponent("record.json"))
    try await store.create(Self.record(seed: 8))
    #expect(try await store.list().count == 1)
  }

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

  @Test func `a write leaves no temporary file behind`() async throws {
    let (store, root) = try fresh()
    defer { withExtendedLifetime(root) {} }
    let record = Self.record(seed: 10)
    try await store.create(record)
    try await store.end(record.id, with: Self.ending)
    let names = try FileManager.default.contentsOfDirectory(
      atPath: root.url.appendingPathComponent("dispatches/\(record.id.value)").path,
    )
    #expect(names == ["record.json"])
  }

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
}

// MARK: - Helpers

private extension FileRecordStoreTests {
  static let ending = Ending(
    state: .succeeded,
    at: Date(timeIntervalSince1970: 1_725_000_100),
    exitStatus: 0,
  )

  static func record(seed: UInt64) -> Record {
    var random = SeededGenerator(seed: seed)
    return Record(
      id: DispatchID(minting: &random, at: seed), backend: "claude/opus", intent: "Prove the store",
      origin: Origin(session: "s_1", host: "claude"),
      startedAt: Date(timeIntervalSince1970: 1_725_000_000 + Double(seed)),
    )
  }

  func fresh() throws -> (FileRecordStore, TemporaryRoot) {
    let root = try TemporaryRoot()
    return (FileRecordStore(root: root.url), root)
  }
}
