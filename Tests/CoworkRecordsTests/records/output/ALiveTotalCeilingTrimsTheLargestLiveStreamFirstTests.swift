import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// What every `OutputStoring` adopter must do, proven on the file store and the
/// memory store alike.
@Suite("records.output.a-live-total-ceiling-trims-the-largest-live-stream-first")
struct ALiveTotalCeilingTrimsTheLargestLiveStreamFirstTests {
  enum Adopter: CaseIterable, CustomTestStringConvertible {
    case file
    case memory

    var testDescription: String {
      "\(self)"
    }
  }

  // @use-case:records.output.a-live-total-ceiling-trims-the-largest-live-stream-first#unit-tests.a-live-total-ceiling-trims-the-largest-live-stream-and-spares-sealed-ones
  @Test(arguments: Adopter.allCases)
  func `a live total ceiling trims the largest live stream and spares sealed ones`(
    adopter: Adopter,
  ) async throws {
    let stage = try await Stage(
      adopter,
      ceilings: OutputCeilings(liveBytesTotal: 20),
      dispatches: 3,
    )
    let (done, small, large) = (stage.ids[0], stage.ids[1], stage.ids[2])
    try await stage.output.append(Data(repeating: 0, count: 50), to: .stdout, of: done)
    try await stage.output.seal(done)
    try await stage.output.append(Data(repeating: 1, count: 5), to: .stdout, of: small)
    try await stage.output.append(Data(repeating: 2, count: 25), to: .stdout, of: large)
    // Trimmed to the ceiling while it was live, sealed at 20, and untouched since.
    #expect(try await stage.output.read(.stdout, of: done).bytes.count == 20)
    #expect(try await stage.output.read(.stdout, of: small).bytes.count == 5)
    #expect(try await stage.output.read(.stdout, of: large).bytes.count == 15)
    #expect(try await stage.output.read(.stdout, of: large).droppedBytes == 10)
  }
  // @use-case:end records.output.a-live-total-ceiling-trims-the-largest-live-stream-first#unit-tests.a-live-total-ceiling-trims-the-largest-live-stream-and-spares-sealed-ones
}

// MARK: - Helpers

private extension ALiveTotalCeilingTrimsTheLargestLiveStreamFirstTests {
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
