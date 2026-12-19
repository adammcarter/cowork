import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// What every `RecordStoring` adopter must do, proven on each. The file store
/// and the memory store pass the same tests, so a suite above Records that uses
/// the memory one is proving something true of the disk as well.
@Suite("records.store.a-created-record-reads-back-equal")
struct ACreatedRecordReadsBackEqualTests {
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

  // @use-case:records.store.a-created-record-reads-back-equal#unit-tests.a-created-record-reads-back-equal
  @Test(arguments: Adopter.allCases)
  func `a created record reads back equal`(adopter: Adopter) async throws {
    let (store, root) = try adopter.make()
    defer { withExtendedLifetime(root) {} }
    let record = Self.record(1)
    try await store.create(record)
    #expect(try await store.read(record.id) == record)
  }

  // @use-case:end records.store.a-created-record-reads-back-equal#unit-tests.a-created-record-reads-back-equal

  // @use-case:records.store.a-created-record-reads-back-equal#unit-tests.a-created-record-reads-back-equal-and-is-owner-only-on-disk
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
  // @use-case:end records.store.a-created-record-reads-back-equal#unit-tests.a-created-record-reads-back-equal-and-is-owner-only-on-disk
}

// MARK: - Helpers

private extension ACreatedRecordReadsBackEqualTests {
  static let ending = Ending(state: .succeeded, at: Date(timeIntervalSince1970: 1_725_000_100))

  static func record(_ seed: UInt64) -> Record {
    var random = SeededGenerator(seed: seed)
    return Record(
      id: DispatchID(minting: &random, at: seed),
      backend: "claude/opus",
      intent: "Prove the store",
      origin: Origin(session: "s_1", host: "claude"),
      startedAt: Date(timeIntervalSince1970: 1_725_000_000 + Double(seed)),
    )
  }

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
