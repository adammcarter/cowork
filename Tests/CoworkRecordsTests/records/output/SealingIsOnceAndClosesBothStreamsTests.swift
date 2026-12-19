import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// What every `OutputStoring` adopter must do, proven on the file store and the
/// memory store alike.
@Suite("records.output.sealing-is-once-and-closes-both-streams")
struct SealingIsOnceAndClosesBothStreamsTests {
  enum Adopter: CaseIterable, CustomTestStringConvertible {
    case file
    case memory

    var testDescription: String {
      "\(self)"
    }
  }

  // @use-case:records.output.sealing-is-once-and-closes-both-streams#unit-tests.sealing-is-once-and-closes-both-streams-to-writes
  @Test(arguments: Adopter.allCases)
  func `sealing is once, and closes both streams to writes`(adopter: Adopter) async throws {
    let stage = try await Stage(adopter, ceilings: .none, dispatches: 1)
    let id = stage.ids[0]
    try await stage.output.append(Data("a".utf8), to: .stdout, of: id)
    try await stage.output.seal(id)
    #expect(try await stage.output.read(.stderr, of: id).sealed)
    await #expect(throws: OutputStoreFailure.alreadySealed(id)) { try await stage.output.seal(id) }
    await #expect(throws: OutputStoreFailure.alreadySealed(id)) {
      try await stage.output.append(Data("b".utf8), to: .stderr, of: id)
    }
    #expect(try await stage.output.read(.stdout, of: id).bytes == Data("a".utf8))
  }

  // @use-case:end records.output.sealing-is-once-and-closes-both-streams#unit-tests.sealing-is-once-and-closes-both-streams-to-writes

  // @use-case:records.output.sealing-is-once-and-closes-both-streams#unit-tests.files-are-owner-only-while-live-and-read-only-once-sealed
  @Test func `files are owner-only while live and read-only once sealed`() async throws {
    let stage = try await fresh()
    let store = stage.store
    let root = stage.root
    let id = stage.id
    defer { withExtendedLifetime(root) {} }
    try await store.append(Data("x".utf8), to: .stdout, of: id)
    let path = root.url.appendingPathComponent("dispatches/\(id.value)/stdout.log").path
    #expect(try FileManager.default
      .attributesOfItem(atPath: path)[.posixPermissions] as? Int == 0o600)
    try await store.seal(id)
    #expect(try FileManager.default
      .attributesOfItem(atPath: path)[.posixPermissions] as? Int == 0o400)
  }
  // @use-case:end records.output.sealing-is-once-and-closes-both-streams#unit-tests.files-are-owner-only-while-live-and-read-only-once-sealed
}

// MARK: - Helpers

private extension SealingIsOnceAndClosesBothStreamsTests {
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
