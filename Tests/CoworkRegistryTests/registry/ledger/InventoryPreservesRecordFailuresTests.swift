import CoworkContract
import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

@Suite("registry.ledger.inventory-preserves-record-failures")
struct InventoryPreservesRecordFailuresTests {
  // @use-case:registry.ledger.inventory-preserves-record-failures#unit-tests.corrupt-neighbor
  @Test func `corrupt neighbor`() async throws {
    let root = try TemporaryRoot()
    let store = FileRecordStore(root: root.url)
    let good = RecordStage.mint()
    let bad = RecordStage.mint(seed: 2)
    try await store.create(RecordStage.record(good))
    try await store.create(RecordStage.record(bad))
    let path = root.url.appending(path: "dispatches/\(bad.value)/record.json")
    try Data("{bad".utf8).write(to: path)
    let reader = ledger(records: store)
    let view = try await reader.snapshot(LedgerFilter(session: "s_1"))
    #expect(view.records.map(\.id) == [good])
    #expect(view.refusals.count == 1)
    #expect(view.summary.unknown == 1)
    do {
      _ = try await reader.status(bad.value)
      Issue.record("corruption was silently accepted")
    } catch {
      guard case .storage(.unreadable(bad, _)) = error else {
        Issue.record("wrong refusal: \(error)")
        return
      }
    }
    try FileManager.default.removeItem(at: path)
    #expect(try await reader.snapshot().records.map(\.id) == [good])
    #expect(try await reader.snapshot().refusals.isEmpty)
  }

  // @use-case:end registry.ledger.inventory-preserves-record-failures#unit-tests.corrupt-neighbor

  // @use-case:registry.ledger.inventory-preserves-record-failures#unit-tests.unknown-membership-is-retained
  @Test func `unknown membership is retained`() async throws {
    let store = MemoryRecordStore()
    let refusal = RecordStoreFailure.unreadable(RecordStage.mint(), "permission denied")
    await store.refuseInventory([refusal])
    let view = try await ledger(records: store).snapshot(LedgerFilter(session: "unknown"))
    #expect(view.records.isEmpty)
    #expect(view.refusals == [refusal])
  }

  // @use-case:end registry.ledger.inventory-preserves-record-failures#unit-tests.unknown-membership-is-retained

  // @use-case:registry.ledger.inventory-preserves-record-failures#unit-tests.unreadable-and-hostile-neighbors
  @Test func `unreadable and hostile neighbors`() async throws {
    let root = try TemporaryRoot()
    let store = FileRecordStore(root: root.url)
    let id = RecordStage.mint()
    try await store.create(RecordStage.record(id))
    let recordFile = root.url.appending(path: "dispatches/\(id.value)/record.json")
    try FileManager.default.removeItem(at: recordFile)
    try FileManager.default.createSymbolicLink(at: recordFile, withDestinationURL: root.url)
    let hostile = root.url.appending(path: "dispatches/not-an-id")
    try FileManager.default.createDirectory(at: hostile, withIntermediateDirectories: false)
    let view = try await ledger(records: store).snapshot()
    #expect(view.records.isEmpty)
    #expect(view.refusals.count == 1)
    guard case .unreadable(id, _) = view.refusals.first else {
      Issue.record("unreadable record must retain its id")
      return
    }
  }

  // @use-case:end registry.ledger.inventory-preserves-record-failures#unit-tests.unreadable-and-hostile-neighbors

  // @use-case:registry.ledger.inventory-preserves-record-failures#unit-tests.many-damaged-neighbors
  @Test(.soak) func `many damaged neighbors`() async throws {
    let store = MemoryRecordStore()
    let failures = (1 ... 2000).map {
      RecordStoreFailure.unreadable(RecordStage.mint(seed: UInt64($0)), "corrupt")
    }
    await store.refuseInventory(failures)
    try await store.create(RecordStage.record(RecordStage.mint(seed: 2001)))
    let view = try await ledger(records: store).snapshot()
    #expect(view.records.count == 1)
    #expect(view.refusals == failures)
    #expect(view.summary.unknown == 2000)
  }
  // @use-case:end registry.ledger.inventory-preserves-record-failures#unit-tests.many-damaged-neighbors
}
