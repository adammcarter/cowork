import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// Records on disk: written once, ended once, never half-visible.
struct FileRecordStoreTests {
  @Test func `a created record reads back equal, and is owner-only on disk`() async throws {
    let (store, root) = try fresh()
    let record = Self.record(seed: 1)
    try await store.create(record)
    #expect(try await store.read(record.id) == record)
    let path = root.appendingPathComponent("dispatches/\(record.id.value)/record.json").path
    let mode = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
    #expect(mode == 0o600)
    let dirMode = try FileManager.default.attributesOfItem(
      atPath: root.appendingPathComponent("dispatches/\(record.id.value)").path,
    )[.posixPermissions] as? Int
    #expect(dirMode == 0o700)
  }

  @Test func `a record that does not exist reads as nil, and cannot be ended or removed`(
  ) async throws {
    let (store, _) = try fresh()
    let id = Self.record(seed: 2).id
    #expect(try await store.read(id) == nil)
    await #expect(throws: RecordStoreFailure.notFound(id)) {
      try await store.end(id, with: Self.ending)
    }
    await #expect(throws: RecordStoreFailure.notFound(id)) { try await store.remove(id) }
  }

  @Test func `creating the same id twice is refused, and the first record stands`() async throws {
    let (store, _) = try fresh()
    let record = Self.record(seed: 3)
    try await store.create(record)
    var second = record
    second.continuation = "other"
    await #expect(throws: RecordStoreFailure.alreadyExists(record.id)) {
      try await store.create(second)
    }
    #expect(try await store.read(record.id) == record)
  }

  @Test func `an ending is written once; a second is refused and the first stands`() async throws {
    let (store, _) = try fresh()
    let record = Self.record(seed: 4)
    try await store.create(record)
    try await store.end(record.id, with: Self.ending)
    #expect(try await store.read(record.id)?.state == .succeeded)
    let again = Ending(state: .failed, at: Date(), reason: "late")
    await #expect(throws: RecordStoreFailure.alreadyEnded(record.id)) {
      try await store.end(record.id, with: again)
    }
    #expect(try await store.read(record.id)?.ending == Self.ending)
  }

  @Test func `a continuation is set on a running record`() async throws {
    let (store, _) = try fresh()
    let record = Self.record(seed: 5)
    try await store.create(record)
    try await store.continueWith("session-abc", for: record.id)
    #expect(try await store.read(record.id)?.continuation == "session-abc")
  }

  @Test func `a running record cannot be removed; an ended one can, with its directory`(
  ) async throws {
    let (store, root) = try fresh()
    let record = Self.record(seed: 6)
    try await store.create(record)
    await #expect(throws: RecordStoreFailure.stillRunning(record.id)) {
      try await store.remove(record.id)
    }
    try await store.end(record.id, with: Self.ending)
    try await store.remove(record.id)
    #expect(try await store.read(record.id) == nil)
    #expect(!FileManager.default.fileExists(
      atPath: root.appendingPathComponent("dispatches/\(record.id.value)").path,
    ))
  }

  @Test func `listing is oldest start first, and filters by session and by running`() async throws {
    let (store, _) = try fresh()
    let base = Date(timeIntervalSince1970: 1_725_000_000)
    var random = SeededGenerator(seed: 7)
    var records: [Record] = []
    for index in [3, 1, 2, 0] {
      let record = Record(
        id: DispatchID(minting: &random, at: UInt64(index)), backend: "b", intent: "i \(index)",
        origin: Origin(session: index.isMultiple(of: 2) ? "even" : "odd"),
        startedAt: base.addingTimeInterval(Double(index)),
      )
      records.append(record)
      try await store.create(record)
    }
    try await store.end(records[0].id, with: Self.ending)
    let listed = try await store.list()
    #expect(listed.map(\.intent) == ["i 0", "i 1", "i 2", "i 3"])
    #expect(try await store.list(session: "even").map(\.intent) == ["i 0", "i 2"])
    #expect(try await store.running().map(\.intent) == ["i 0", "i 1", "i 2"])
  }

  @Test func `a directory whose name is not an id is not a record`() async throws {
    let (store, root) = try fresh()
    let stray = root.appendingPathComponent("dispatches/not-an-id", isDirectory: true)
    try FileManager.default.createDirectory(at: stray, withIntermediateDirectories: true)
    try Data("{}".utf8).write(to: stray.appendingPathComponent("record.json"))
    try await store.create(Self.record(seed: 8))
    #expect(try await store.list().count == 1)
  }

  @Test func `a record whose bytes are not a record is refused by name, not read as empty`(
  ) async throws {
    let (store, root) = try fresh()
    let record = Self.record(seed: 9)
    try await store.create(record)
    try Data("{ not json".utf8).write(
      to: root.appendingPathComponent("dispatches/\(record.id.value)/record.json"),
    )
    await #expect(throws: RecordStoreFailure.self) { try await store.read(record.id) }
  }

  @Test func `a write leaves no temporary file behind`() async throws {
    let (store, root) = try fresh()
    let record = Self.record(seed: 10)
    try await store.create(record)
    try await store.end(record.id, with: Self.ending)
    let names = try FileManager.default.contentsOfDirectory(
      atPath: root.appendingPathComponent("dispatches/\(record.id.value)").path,
    )
    #expect(names == ["record.json"])
  }

  @Test func `many writers to one store take turns and every record survives`() async throws {
    let (store, _) = try fresh()
    let records = (1 ... 50).map { Self.record(seed: UInt64($0)) }
    try await withThrowingTaskGroup(of: Void.self) { group in
      for record in records {
        group.addTask {
          try await store.create(record)
          try await store.continueWith("c", for: record.id)
          try await store.end(record.id, with: Self.ending)
        }
      }
      try await group.waitForAll()
    }
    let listed = try await store.list()
    #expect(listed.count == 50)
    #expect(listed.allSatisfy { $0.continuation == "c" && $0.state == .succeeded })
  }

  @Test func `the file is readable JSON with stable keys and iso dates`() async throws {
    let (store, root) = try fresh()
    let record = Self.record(seed: 11)
    try await store.create(record)
    let text = try String(
      contentsOf: root.appendingPathComponent("dispatches/\(record.id.value)/record.json"),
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

  func fresh() throws -> (FileRecordStore, URL) {
    let root = try TemporaryRoot()
    return (FileRecordStore(root: root.url), root.url)
  }
}
