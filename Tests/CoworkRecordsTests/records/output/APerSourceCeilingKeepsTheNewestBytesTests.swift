import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// What every `OutputStoring` adopter must do, proven on the file store and the
/// memory store alike.
@Suite("records.output.a-per-source-ceiling-keeps-the-newest-bytes")
struct APerSourceCeilingKeepsTheNewestBytesTests {
  // @use-case:records.output.a-per-source-ceiling-keeps-the-newest-bytes#unit-tests.a-per-source-ceiling-keeps-the-newest-bytes-and-counts-the-dropped
  @Test(arguments: Adopter.allCases)
  private func `a per-source ceiling keeps the newest bytes and counts the dropped`(
    adopter: Adopter,
  ) async throws {
    let stage = try await Stage(
      adopter,
      ceilings: OutputCeilings(liveBytesPerSource: 10),
      dispatches: 1,
    )
    let id = stage.ids[0]
    try await stage.output.append(Data("0123456789".utf8), to: .stdout, of: id)
    try await stage.output.append(Data("abcdef".utf8), to: .stdout, of: id)
    let out = try await stage.output.read(.stdout, of: id)
    #expect(out.bytes == Data("6789abcdef".utf8))
    #expect(out.droppedBytes == 6)
  }

  // @use-case:end records.output.a-per-source-ceiling-keeps-the-newest-bytes#unit-tests.a-per-source-ceiling-keeps-the-newest-bytes-and-counts-the-dropped

  // @use-case:records.output.a-per-source-ceiling-keeps-the-newest-bytes#unit-tests.one-write-larger-than-the-ceiling-keeps-only-its-tail
  @Test func `one write larger than the ceiling keeps only its tail`() async throws {
    let stage = try await fresh(ceilings: OutputCeilings(liveBytesPerSource: 4))
    let store = stage.store
    let root = stage.root
    let id = stage.id
    defer { withExtendedLifetime(root) {} }
    try await store.append(Data("abcdefgh".utf8), to: .stdout, of: id)
    let out = try await store.read(.stdout, of: id)
    #expect(out.bytes == Data("efgh".utf8))
    #expect(out.droppedBytes == 4)
  }

  // @use-case:end records.output.a-per-source-ceiling-keeps-the-newest-bytes#unit-tests.one-write-larger-than-the-ceiling-keeps-only-its-tail

  // @use-case:records.output.a-per-source-ceiling-keeps-the-newest-bytes#unit-tests.a-megabyte-ceiling-holds-under-ten-megabytes-of-writes-in-bounded-time
  @Test(.soak) func `a megabyte ceiling holds under ten megabytes of writes, in bounded time`(
  ) async throws {
    let root = try TemporaryRoot()
    let records = FileRecordStore(root: root.url)
    let store = try FileOutputStore(
      root: root.url,
      ceilings: OutputCeilings(liveBytesPerSource: 1 << 20),
    )
    var random = SeededGenerator(seed: 1)
    let id = DispatchID(minting: &random, at: 1)
    try await records.create(Record(
      id: id, backend: "b", intent: "Soak", origin: Origin(session: "s"), startedAt: Date(),
    ))
    let chunk = Data(repeating: UInt8(ascii: "x"), count: 64 << 10)
    // Bounded is the work the appends do, counted on the one thread they all
    // run on: on the wall it would include every test sharing the pool.
    let (_, cost) = try await ThreadWork.cost {
      for _ in 0 ..< 160 {
        try await store.append(chunk, to: .stdout, of: id)
      }
    }
    let out = try await store.read(.stdout, of: id)
    #expect(out.bytes.count == 1 << 20)
    #expect(out.droppedBytes == 9 << 20)
    #expect(cost < .seconds(10), "appended in \(cost) of processor time")
  }
  // @use-case:end records.output.a-per-source-ceiling-keeps-the-newest-bytes#unit-tests.a-megabyte-ceiling-holds-under-ten-megabytes-of-writes-in-bounded-time
}

// MARK: - Helpers

private extension APerSourceCeilingKeepsTheNewestBytesTests {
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

  /// One dispatch's file store, id and root; the root is kept so the directory
  /// lives as long as the test does.
  struct Disk {
    let store: FileOutputStore
    let id: DispatchID
    let root: TemporaryRoot
  }

  static func record(_ id: DispatchID) -> Record {
    Record(
      id: id,
      backend: "b",
      intent: "Keep output",
      origin: Origin(session: "s"),
      startedAt: Date(timeIntervalSince1970: 1_725_000_000),
    )
  }

  /// A root with one record already created, for the tests about one dispatch. The root
  /// is handed back so the test keeps it alive; it is removed when the test lets go.
  func fresh(ceilings: OutputCeilings = .none) async throws -> Disk {
    let root = try TemporaryRoot()
    var random = SeededGenerator(seed: 1)
    let id = DispatchID(minting: &random, at: 1)
    try await FileRecordStore(root: root.url).create(Self.record(id))
    return Disk(store: FileOutputStore(root: root.url, ceilings: ceilings), id: id, root: root)
  }
}
