import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// What every `RecordStoring` adopter must do, proven on each. The file store
/// and the memory store pass the same tests, so a suite above Records that uses
/// the memory one is proving something true of the disk as well.
@Suite("records.store.listing-is-oldest-first-with-session-and-running-filters")
struct ListingIsOldestFirstWithSessionAndRunningFiltersTests {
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

  // @use-case:records.store.listing-is-oldest-first-with-session-and-running-filters#unit-tests.listing-is-oldest-first-and-the-protocol-s-filters-follow
  @Test(arguments: Adopter.allCases)
  func `listing is oldest first, and the protocol's filters follow`(adopter: Adopter) async throws {
    let (store, root) = try adopter.make()
    defer { withExtendedLifetime(root) {} }
    var records: [Record] = []
    for index in [3, 1, 2, 0] {
      var record = Self.record(UInt64(index))
      record = Record(
        id: record.id,
        backend: record.backend,
        intent: "i \(index)",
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
    #expect(try await store.uncompleted().map(\.intent) == ["i 0", "i 1", "i 2", "i 3"])
    try await store.complete(records[0].id, with: Completion(at: Date(), processObserved: true))
    #expect(try await store.uncompleted().map(\.intent) == ["i 0", "i 1", "i 2"])
  }
  // @use-case:end records.store.listing-is-oldest-first-with-session-and-running-filters#unit-tests.listing-is-oldest-first-and-the-protocol-s-filters-follow
}

// MARK: - Helpers

private extension ListingIsOldestFirstWithSessionAndRunningFiltersTests {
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
