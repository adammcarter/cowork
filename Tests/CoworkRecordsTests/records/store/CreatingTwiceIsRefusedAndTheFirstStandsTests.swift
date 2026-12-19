import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// What every `RecordStoring` adopter must do, proven on each. The file store
/// and the memory store pass the same tests, so a suite above Records that uses
/// the memory one is proving something true of the disk as well.
@Suite("records.store.creating-twice-is-refused-and-the-first-stands")
struct CreatingTwiceIsRefusedAndTheFirstStandsTests {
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

  // @use-case:records.store.creating-twice-is-refused-and-the-first-stands#unit-tests.creating-twice-is-refused-and-the-first-stands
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
  // @use-case:end records.store.creating-twice-is-refused-and-the-first-stands#unit-tests.creating-twice-is-refused-and-the-first-stands
}

// MARK: - Helpers

private extension CreatingTwiceIsRefusedAndTheFirstStandsTests {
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
