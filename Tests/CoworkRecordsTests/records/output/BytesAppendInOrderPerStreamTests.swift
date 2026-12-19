import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// What every `OutputStoring` adopter must do, proven on the file store and the
/// memory store alike.
@Suite("records.output.bytes-append-in-order-per-stream")
struct BytesAppendInOrderPerStreamTests {
  enum Adopter: CaseIterable, CustomTestStringConvertible {
    case file
    case memory

    var testDescription: String {
      "\(self)"
    }
  }

  // @use-case:records.output.bytes-append-in-order-per-stream#unit-tests.bytes-append-in-order-per-stream-and-read-back-exactly
  @Test(arguments: Adopter.allCases)
  func `bytes append in order per stream and read back exactly`(adopter: Adopter) async throws {
    let stage = try await Stage(adopter, ceilings: .none, dispatches: 1)
    let id = stage.ids[0]
    try await stage.output.append(Data("hello ".utf8), to: .stdout, of: id)
    try await stage.output.append(Data("world".utf8), to: .stdout, of: id)
    try await stage.output.append(Data((0 ... 255).map { UInt8($0) }), to: .stderr, of: id)
    #expect(try await stage.output.read(.stdout, of: id).bytes == Data("hello world".utf8))
    #expect(try await stage.output.read(.stderr, of: id).bytes.count == 256)
    #expect(try await stage.output.read(.stdout, of: id).droppedBytes == 0)
  }

  // @use-case:end records.output.bytes-append-in-order-per-stream#unit-tests.bytes-append-in-order-per-stream-and-read-back-exactly

  // @use-case:records.output.bytes-append-in-order-per-stream#unit-tests.hostile-text-is-kept-byte-for-byte
  @Test(arguments: Hostile.strings)
  func `hostile text is kept byte for byte`(text: String) async throws {
    let stage = try await fresh()
    let store = stage.store
    let root = stage.root
    let id = stage.id
    defer { withExtendedLifetime(root) {} }
    try await store.append(Data(text.utf8), to: .stdout, of: id)
    #expect(try await store.read(.stdout, of: id).bytes == Data(text.utf8))
  }
  // @use-case:end records.output.bytes-append-in-order-per-stream#unit-tests.hostile-text-is-kept-byte-for-byte
}

// MARK: - Helpers

private extension BytesAppendInOrderPerStreamTests {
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
