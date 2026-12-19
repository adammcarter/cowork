import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// What every `RecordStoring` adopter must do, proven on each. The file store
/// and the memory store pass the same tests, so a suite above Records that uses
/// the memory one is proving something true of the disk as well.
@Suite("records.store.an-ending-is-written-once")
struct AnEndingIsWrittenOnceTests {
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

  // @use-case:records.store.an-ending-is-written-once#unit-tests.an-ending-is-written-once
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
  // @use-case:end records.store.an-ending-is-written-once#unit-tests.an-ending-is-written-once
}

// MARK: - Helpers

private extension AnEndingIsWrittenOnceTests {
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
}
