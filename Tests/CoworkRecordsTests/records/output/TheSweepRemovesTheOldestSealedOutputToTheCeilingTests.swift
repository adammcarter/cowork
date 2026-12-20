import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// What every `OutputStoring` adopter must do, proven on the file store and the
/// memory store alike.
@Suite("records.output.the-sweep-removes-the-oldest-sealed-output-to-the-ceiling")
struct TheSweepRemovesTheOldestSealedOutputToTheCeilingTests {
  // @use-case:records.output.the-sweep-removes-the-oldest-sealed-output-to-the-ceiling#unit-tests.sealed-bytes-exclude-live-output-and-the-sweep-removes-oldest-to-the-ceiling
  @Test(arguments: Adopter.allCases)
  private func `sealed bytes exclude live output and the sweep removes oldest to the ceiling`(
    adopter: Adopter,
  ) async throws {
    let stage = try await Stage(
      adopter,
      ceilings: OutputCeilings(sealedBytesTotal: 250),
      dispatches: 5,
    )
    for (index, id) in stage.ids.enumerated() {
      try await stage.output.append(Data(repeating: 0, count: 100), to: .stdout, of: id)
      if index < 4 {
        try await stage.output.seal(id)
      }
    }
    #expect(try await stage.output.sealedBytes() == 400, "the fifth is live and not counted")
    let removed = try await stage.output.sweepSealed()
    #expect(removed == [stage.ids[0], stage.ids[1]])
    #expect(try await stage.output.sealedBytes() == 200)
    #expect(try await stage.output.read(.stdout, of: stage.ids[0]).bytes.isEmpty)
    #expect(try await stage.output.read(.stdout, of: stage.ids[0]).sealed)
    #expect(
      try await stage.output.read(.stdout, of: stage.ids[4]).bytes.count == 100,
      "live output is never swept",
    )
    #expect(try await stage.output.sweepSealed().isEmpty)
  }

  // @use-case:end records.output.the-sweep-removes-the-oldest-sealed-output-to-the-ceiling#unit-tests.sealed-bytes-exclude-live-output-and-the-sweep-removes-oldest-to-the-ceiling

  // @use-case:records.output.the-sweep-removes-the-oldest-sealed-output-to-the-ceiling#unit-tests.a-thousand-sealed-dispatches-sweep-to-the-ceiling-in-bounded-time
  @Test(.soak) func `a thousand sealed dispatches sweep to the ceiling in bounded time`(
  ) async throws {
    let root = try TemporaryRoot()
    let records = FileRecordStore(root: root.url)
    let store = try FileOutputStore(
      root: root.url,
      ceilings: OutputCeilings(sealedBytesTotal: 100 * 1000),
    )
    var random = SeededGenerator(seed: 2)
    for index in 0 ..< 1000 {
      let id = DispatchID(minting: &random, at: UInt64(index))
      try await records.create(Record(
        id: id, backend: "b", intent: "Soak", origin: Origin(session: "s"), startedAt: Date(),
      ))
      try await store.append(Data(repeating: 0, count: 1000), to: .stdout, of: id)
      try await store.seal(id)
    }
    let (removed, cost) = try await ThreadWork.cost { try await store.sweepSealed() }
    #expect(removed.count == 900)
    #expect(try await store.sealedBytes() == 100 * 1000)
    #expect(cost < .seconds(10), "swept in \(cost) of processor time")
  }
  // @use-case:end records.output.the-sweep-removes-the-oldest-sealed-output-to-the-ceiling#unit-tests.a-thousand-sealed-dispatches-sweep-to-the-ceiling-in-bounded-time
}

// MARK: - Helpers

private extension TheSweepRemovesTheOldestSealedOutputToTheCeilingTests {
  enum Adopter: CaseIterable, CustomTestStringConvertible {
    case file
    case memory

    var testDescription: String {
      "\(self)"
    }
  }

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
