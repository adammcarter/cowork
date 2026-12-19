import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// What is true of the file store alone: the disk. Everything both adopters
/// share is in the contract suite.
@Suite("records.output.a-corrupt-ledger-is-refused")
struct ACorruptLedgerIsRefusedTests {
  // @use-case:records.output.a-corrupt-ledger-is-refused#unit-tests.hostile-dropped-counters-are-corrupt-before-any-trim
  @Test(arguments: [
    -1,
    Int.min,
    Int.max,
    Int.max - 1,
    1 << 53,
  ])
  func `hostile dropped counters are corrupt before any trim`(count: Int) async throws {
    let stage = try await fresh(ceilings: OutputCeilings(liveBytesPerSource: 1))
    try await stage.store.append(Data(), to: .stdout, of: stage.id)
    let ledger = stage.root.url.appending(path: "dispatches/\(stage.id.value)/output.json")
    let bytes = Data("{\"dropped\":{\"stdout\":\(count)}}".utf8)
    try bytes.write(to: ledger)
    await #expect(throws: OutputStoreFailure.self) {
      try await stage.store.read(.stdout, of: stage.id)
    }
    #expect(try Data(contentsOf: ledger) == bytes, "a refusal leaves corrupt input untouched")
  }

  // @use-case:end records.output.a-corrupt-ledger-is-refused#unit-tests.hostile-dropped-counters-are-corrupt-before-any-trim

  // @use-case:records.output.a-corrupt-ledger-is-refused#unit-tests.a-trim-cannot-grow-a-valid-counter-past-its-bound
  @Test(arguments: [
    false,
    true,
  ])
  func `a trim cannot grow a valid counter past its bound`(global: Bool) async throws {
    let stage = try await fresh(ceilings: OutputCeilings(
      liveBytesPerSource: global ? nil : 1, liveBytesTotal: global ? 1 : nil,
    ))
    try await stage.store.append(Data(), to: .stdout, of: stage.id)
    let ledger = stage.root.url.appending(path: "dispatches/\(stage.id.value)/output.json")
    let count = (1 << 53) - 1
    try Data("{\"dropped\":{\"stdout\":\(count)}}".utf8).write(to: ledger)
    #expect(try await stage.store.read(.stdout, of: stage.id).droppedBytes == count)
    await #expect(throws: OutputStoreFailure.self) {
      try await stage.store.append(Data("ab".utf8), to: .stdout, of: stage.id)
    }
  }

  // @use-case:end records.output.a-corrupt-ledger-is-refused#unit-tests.a-trim-cannot-grow-a-valid-counter-past-its-bound

  // @use-case:records.output.a-corrupt-ledger-is-refused#unit-tests.a-corrupt-ledger-is-refused-by-name-not-read-as-a-fresh-one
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
  // @use-case:end records.output.a-corrupt-ledger-is-refused#unit-tests.a-corrupt-ledger-is-refused-by-name-not-read-as-a-fresh-one
}

// MARK: - Helpers

private extension ACorruptLedgerIsRefusedTests {
  /// One dispatch's store, id and root. The root is kept so the directory lives
  /// as long as the test does.
  struct Stage {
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
  func fresh(ceilings: OutputCeilings = .none) async throws -> Stage {
    let root = try TemporaryRoot()
    var random = SeededGenerator(seed: 1)
    let id = DispatchID(minting: &random, at: 1)
    try await FileRecordStore(root: root.url).create(Self.record(id))
    return Stage(store: FileOutputStore(root: root.url, ceilings: ceilings), id: id, root: root)
  }
}
