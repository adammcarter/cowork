import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// What every `RecordStoring` adopter must do, proven on each. The file store
/// and the memory store pass the same tests, so a suite above Records that uses
/// the memory one is proving something true of the disk as well.
@Suite("records.store.an-unknown-id-reads-nil-and-every-change-to-it-is-refused")
struct AnUnknownIdReadsNilAndEveryChangeToItIsRefusedTests {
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

  // @use-case:records.store.an-unknown-id-reads-nil-and-every-change-to-it-is-refused#unit-tests.an-unknown-id-reads-nil-and-cannot-be-ended-continued-or-removed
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
  // @use-case:end records.store.an-unknown-id-reads-nil-and-every-change-to-it-is-refused#unit-tests.an-unknown-id-reads-nil-and-cannot-be-ended-continued-or-removed
}

// MARK: - Helpers

private extension AnUnknownIdReadsNilAndEveryChangeToItIsRefusedTests {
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
