import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// What every `RecordStoring` adopter must do, proven on each. The file store
/// and the memory store pass the same tests, so a suite above Records that uses
/// the memory one is proving something true of the disk as well.
struct RecordStoringContractTests {
  /// The adopters under contract, each built fresh per case.
  enum Adopter: CaseIterable, CustomTestStringConvertible {
    case file
    case memory

    var testDescription: String {
      "\(self)"
    }

    func make() throws -> (any RecordStoring, TemporaryRoot?) {
      switch self {
      case .file:
        let root = try TemporaryRoot()
        return (FileRecordStore(root: root.url), root)
      case .memory:
        return (MemoryRecordStore(), nil)
      }
    }
  }

  @Test(arguments: Adopter.allCases)
  func `a created record reads back equal`(adopter: Adopter) async throws {
    let (store, root) = try adopter.make()
    defer { withExtendedLifetime(root) {} }
    let record = Self.record(1)
    try await store.create(record)
    #expect(try await store.read(record.id) == record)
  }

  @Test(arguments: Adopter.allCases)
  func `an unknown id reads nil and cannot be ended, continued or removed`(
    adopter: Adopter,
  ) async throws {
    let (store, root) = try adopter.make()
    defer { withExtendedLifetime(root) {} }
    let id = Self.record(2).id
    #expect(try await store.read(id) == nil)
    await #expect(throws: RecordStoreFailure.notFound(id)) { try await store.end(
      id,
      with: Self.ending,
    ) }
    await #expect(throws: RecordStoreFailure.notFound(id)) { try await store.continueWith(
      "c",
      for: id,
    ) }
    await #expect(throws: RecordStoreFailure.notFound(id)) { try await store.remove(id) }
  }

  @Test(arguments: Adopter.allCases)
  func `creating twice is refused and the first stands`(adopter: Adopter) async throws {
    let (store, root) = try adopter.make()
    defer { withExtendedLifetime(root) {} }
    let record = Self.record(3)
    try await store.create(record)
    var second = record
    second.continuation = "other"
    await #expect(throws: RecordStoreFailure.alreadyExists(record.id)) {
      try await store.create(second)
    }
    #expect(try await store.read(record.id) == record)
  }

  @Test(arguments: Adopter.allCases)
  func `an ending is written once`(adopter: Adopter) async throws {
    let (store, root) = try adopter.make()
    defer { withExtendedLifetime(root) {} }
    let record = Self.record(4)
    try await store.create(record)
    try await store.end(record.id, with: Self.ending)
    await #expect(throws: RecordStoreFailure.alreadyEnded(record.id)) {
      try await store.end(record.id, with: Ending(state: .failed, at: Date()))
    }
    #expect(try await store.read(record.id)?.ending == Self.ending)
  }

  @Test(arguments: Adopter.allCases)
  func `a continuation lands, and removal needs an ending`(adopter: Adopter) async throws {
    let (store, root) = try adopter.make()
    defer { withExtendedLifetime(root) {} }
    let record = Self.record(5)
    try await store.create(record)
    try await store.continueWith("c", for: record.id)
    #expect(try await store.read(record.id)?.continuation == "c")
    await #expect(throws: RecordStoreFailure.stillRunning(record.id)) {
      try await store.remove(record.id)
    }
    try await store.end(record.id, with: Self.ending)
    try await store.remove(record.id)
    #expect(try await store.read(record.id) == nil)
  }

  @Test(arguments: Adopter.allCases)
  func `listing is oldest first, and the protocol's filters follow`(adopter: Adopter) async throws {
    let (store, root) = try adopter.make()
    defer { withExtendedLifetime(root) {} }
    var records: [Record] = []
    for index in [3, 1, 2, 0] {
      var record = Self.record(UInt64(index))
      record = Record(
        id: record.id, backend: record.backend, intent: "i \(index)",
        origin: Origin(session: index.isMultiple(of: 2) ? "even" : "odd"),
        startedAt: Date(timeIntervalSince1970: 1_725_000_000 + Double(index)),
      )
      records.append(record)
      try await store.create(record)
    }
    try await store.end(records[0].id, with: Self.ending)
    #expect(try await store.list().map(\.intent) == ["i 0", "i 1", "i 2", "i 3"])
    #expect(try await store.list(session: "even").map(\.intent) == ["i 0", "i 2"])
    #expect(try await store.running().map(\.intent) == ["i 0", "i 1", "i 2"])
  }

  @Test(arguments: Adopter.allCases)
  func `many writers take turns and every record survives`(adopter: Adopter) async throws {
    let (store, root) = try adopter.make()
    defer { withExtendedLifetime(root) {} }
    let records = (1 ... 50).map { Self.record(UInt64($0)) }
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
}

// MARK: - Helpers

private extension RecordStoringContractTests {
  static let ending = Ending(state: .succeeded, at: Date(timeIntervalSince1970: 1_725_000_100))

  static func record(_ seed: UInt64) -> Record {
    var random = SeededGenerator(seed: seed)
    return Record(
      id: DispatchID(minting: &random, at: seed), backend: "claude/opus", intent: "Prove the store",
      origin: Origin(session: "s_1", host: "claude"),
      startedAt: Date(timeIntervalSince1970: 1_725_000_000 + Double(seed)),
    )
  }
}
