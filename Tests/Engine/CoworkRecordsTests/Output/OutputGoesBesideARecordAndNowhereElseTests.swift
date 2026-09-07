//: @use-case:records.output.output_goes_beside_a_record_and_nowhere_else
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// What every `OutputStoring` adopter must do, proven on the file store and the
/// memory store alike.
@Suite("records.output.output_goes_beside_a_record_and_nowhere_else")
struct OutputGoesBesideARecordAndNowhereElseTests {
  enum Adopter: CaseIterable, CustomTestStringConvertible {
    case file
    case memory

    var testDescription: String {
      "\(self)"
    }
  }

  @Test(arguments: Adopter.allCases)
  func `a stream never written is empty, and an unknown dispatch is refused`(
    adopter: Adopter,
  ) async throws {
    let stage = try await Stage(adopter, ceilings: .none, dispatches: 1)
    #expect(try await stage.output.read(.stdout, of: stage.ids[0]) == .empty)
    var random = SeededGenerator(seed: 99)
    let stranger = DispatchID(minting: &random, at: 9)
    await #expect(throws: OutputStoreFailure.noSuchDispatch(stranger)) {
      try await stage.output.append(Data("x".utf8), to: .stdout, of: stranger)
    }
  }
}

// MARK: - Helpers

private extension OutputGoesBesideARecordAndNowhereElseTests {
  /// An adopter with `dispatches` records already created, ids in creation order.
  struct Stage {
    let output: any OutputStoring
    let ids: [DispatchID]
    let root: TemporaryRoot?

    init(_ adopter: Adopter, ceilings: OutputCeilings, dispatches: Int) async throws {
      var random = SeededGenerator(seed: 1)
      var ids: [DispatchID] = []
      for index in 0 ..< dispatches {
        ids.append(DispatchID(minting: &random, at: UInt64(index)))
      }
      func record(_ id: DispatchID) -> Record {
        Record(
          id: id,
          backend: "b",
          intent: "Keep output",
          origin: Origin(session: "s"),
          startedAt: Date(timeIntervalSince1970: 1_725_000_000),
        )
      }
      switch adopter {
      case .file:
        let root = try TemporaryRoot()
        let records = FileRecordStore(root: root.url)
        for id in ids {
          try await records.create(record(id))
        }
        output = FileOutputStore(root: root.url, ceilings: ceilings)
        self.root = root
      case .memory:
        let records = MemoryRecordStore()
        for id in ids {
          try await records.create(record(id))
        }
        output = MemoryOutputStore(records: records, ceilings: ceilings)
        root = nil
      }
      self.ids = ids
    }
  }
}

//: @use-case:end records.output.output_goes_beside_a_record_and_nowhere_else
