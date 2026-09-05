import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// What is true of the file store alone: the disk. Everything both adopters
/// share is in the contract suite.
struct FileOutputStoreTests {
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

  // MARK: Ceilings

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

  @Test func `a corrupt ledger is refused by name, not read as a fresh one`() async throws {
    let stage = try await fresh()
    let store = stage.store
    let root = stage.root
    let id = stage.id
    defer { withExtendedLifetime(root) {} }
    try await store.append(Data("x".utf8), to: .stdout, of: id)
    try Data("{ nope".utf8)
      .write(to: root.url.appendingPathComponent("dispatches/\(id.value)/output.json"))
    await #expect(throws: OutputStoreFailure.self) { try await store.read(.stdout, of: id) }
  }
}

// MARK: - Helpers

private extension FileOutputStoreTests {
  /// One dispatch's store, id and root. The root is kept so the directory lives
  /// as long as the test does.
  struct Stage {
    let store: FileOutputStore
    let id: DispatchID
    let root: TemporaryRoot
  }

  static func record(_ id: DispatchID) -> Record {
    Record(
      id: id, backend: "b", intent: "Keep output", origin: Origin(session: "s"),
      startedAt: Date(timeIntervalSince1970: 1_725_000_000),
    )
  }

  /// A root with one record already created, for the tests about one dispatch. The root
  /// is handed back so the test keeps it alive; it is removed when the test lets go.
  func fresh(ceilings: OutputCeilings = .none) async throws -> Stage {
    let root = try TemporaryRoot()
    var random = SeededGenerator(seed: 1)
    let id = DispatchID(minting: &random, at: 1)
    try await FileRecordStore(root: root.url).create(Self.record(id))
    return Stage(store: FileOutputStore(root: root.url, ceilings: ceilings), id: id, root: root)
  }
}
