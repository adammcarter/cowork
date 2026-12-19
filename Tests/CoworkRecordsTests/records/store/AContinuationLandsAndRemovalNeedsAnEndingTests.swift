import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// What every `RecordStoring` adopter must do, proven on each. The file store
/// and the memory store pass the same tests, so a suite above Records that uses
/// the memory one is proving something true of the disk as well.
@Suite("records.store.a-continuation-lands-and-removal-needs-an-ending")
struct AContinuationLandsAndRemovalNeedsAnEndingTests {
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

  // @use-case:records.store.a-continuation-lands-and-removal-needs-an-ending#unit-tests.a-continuation-lands-and-removal-needs-an-ending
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
    await #expect(throws: RecordStoreFailure.self) { try await store.remove(record.id) }
    #expect(try await store.read(record.id)?.ending == Self.ending)
    try await store.complete(record.id, with: Completion(at: Date(), processObserved: true))
    try await store.remove(record.id)
    #expect(try await store.read(record.id) == nil)
  }
  // @use-case:end records.store.a-continuation-lands-and-removal-needs-an-ending#unit-tests.a-continuation-lands-and-removal-needs-an-ending
}

// MARK: - Helpers

private extension AContinuationLandsAndRemovalNeedsAnEndingTests {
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
