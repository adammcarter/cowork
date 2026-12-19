import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// What every `OutputStoring` adopter must do, proven on the file store and the
/// memory store alike.
@Suite("records.output.concurrent-appends-all-arrive")
struct ConcurrentAppendsAllArriveTests {
  enum Adopter: CaseIterable, CustomTestStringConvertible {
    case file
    case memory

    var testDescription: String {
      "\(self)"
    }
  }

  // @use-case:records.output.concurrent-appends-all-arrive#unit-tests.two-hundred-concurrent-appends-all-arrive
  @Test(arguments: Adopter.allCases)
  func `two hundred concurrent appends all arrive`(adopter: Adopter) async throws {
    let stage = try await Stage(adopter, ceilings: .none, dispatches: 1)
    let id = stage.ids[0]
    try await withThrowingTaskGroup(of: Void.self) { group in
      for index in 0 ..< 200 {
        group.addTask { try await stage.output.append(Data("\(index),".utf8), to: .stdout, of: id) }
      }
      try await group.waitForAll()
    }
    let text = try await String(decoding: stage.output.read(.stdout, of: id).bytes, as: UTF8.self)
    #expect(Set(text.split(separator: ",").compactMap { Int($0) }) == Set(0 ..< 200))
  }
  // @use-case:end records.output.concurrent-appends-all-arrive#unit-tests.two-hundred-concurrent-appends-all-arrive
}

// MARK: - Helpers

private extension ConcurrentAppendsAllArriveTests {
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
