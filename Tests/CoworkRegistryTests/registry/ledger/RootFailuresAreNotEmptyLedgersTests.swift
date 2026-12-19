import CoworkContract
import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

@Suite("registry.ledger.root-failures-are-not-empty-ledgers")
struct RootFailuresAreNotEmptyLedgersTests {
  // @use-case:registry.ledger.root-failures-are-not-empty-ledgers#unit-tests.missing-root-stays-missing
  @Test func `missing root stays missing`() async throws {
    let parent = try TemporaryRoot()
    let missing = parent.url.appending(path: "missing")
    let reader = ledger(records: FileRecordStore(root: missing))
    let view = try await reader.snapshot()
    #expect(view.records.isEmpty)
    #expect(view.refusals.isEmpty)
    #expect(view.summary.total == 0)
    #expect(view.currentTags.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: missing.path))
  }

  // @use-case:end registry.ledger.root-failures-are-not-empty-ledgers#unit-tests.missing-root-stays-missing

  // @use-case:registry.ledger.root-failures-are-not-empty-ledgers#unit-tests.failed-enumeration
  @Test func `failed enumeration`() async throws {
    let store = MemoryRecordStore()
    let refusal = RecordStoreFailure.unreadable(nil, "root denied")
    await store.failInventory(refusal)
    await #expect(throws: refusal) { try await ledger(records: store).snapshot() }
    let root = try TemporaryRoot()
    try Data().write(to: root.url.appending(path: "dispatches"))
    do {
      _ = try await ledger(records: FileRecordStore(root: root.url)).snapshot()
      Issue.record("enumeration fault was answered empty")
    } catch {
      guard case .unreadable(nil, _) = error else {
        Issue.record("wrong root failure: \(error)")
        return
      }
    }
  }

  // @use-case:end registry.ledger.root-failures-are-not-empty-ledgers#unit-tests.failed-enumeration

  // @use-case:registry.ledger.root-failures-are-not-empty-ledgers#unit-tests.repeated-empty-reads
  @Test(.soak) func `repeated empty reads`() async throws {
    let root = try TemporaryRoot()
    let dispatches = root.url.appending(path: "dispatches")
    try FileManager.default.createDirectory(at: dispatches, withIntermediateDirectories: false)
    let reader = ledger(records: FileRecordStore(root: root.url))
    for _ in 0 ..< 200 {
      #expect(try await reader.snapshot().records.isEmpty)
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: dispatches.path).isEmpty)
  }
  // @use-case:end registry.ledger.root-failures-are-not-empty-ledgers#unit-tests.repeated-empty-reads
}
