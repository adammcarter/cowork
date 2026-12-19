import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// What every `RecordStoring` adopter must do, proven on each. The file store
/// and the memory store pass the same tests, so a suite above Records that uses
/// the memory one is proving something true of the disk as well.
@Suite("records.store.many-writers-take-turns")
struct ManyWritersTakeTurnsTests {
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

  // @use-case:records.store.many-writers-take-turns#unit-tests.many-writers-take-turns-and-every-record-survives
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
  // @use-case:end records.store.many-writers-take-turns#unit-tests.many-writers-take-turns-and-every-record-survives
}

// MARK: - Helpers

private extension ManyWritersTakeTurnsTests {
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
