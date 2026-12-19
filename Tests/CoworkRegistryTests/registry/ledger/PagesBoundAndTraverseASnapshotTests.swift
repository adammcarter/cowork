import CoworkContract
import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

@Suite("registry.ledger.pages-bound-and-traverse-a-snapshot")
struct PagesBoundAndTraverseASnapshotTests {
  // @use-case:registry.ledger.pages-bound-and-traverse-a-snapshot#unit-tests.traversal-and-stable-capture
  @Test func `traversal and stable capture`() async throws {
    let store = MemoryRecordStore()
    for seed in 1 ...
      7
    {
      try await store.create(RecordStage.record(RecordStage.mint(seed: UInt64(seed))))
    }
    let view = try await ledger(records: store).snapshot()
    try await store.create(RecordStage.record(RecordStage.mint(seed: 8)))
    var ids: [DispatchID] = []
    var offset = 0
    repeat {
      let page = try view.page(offset: offset, limit: 2)
      #expect(page.records.count <= 2)
      ids += page.records.map(\.id)
      guard let next = page.nextOffset else { break }
      #expect(next > offset)
      offset = next
    } while offset < 100
    #expect(ids == view.records.map(\.id))
    #expect(ids.count == 7)
    #expect(try view.page(limit: Int.max).records.count == 7)
    #expect(try view.page(offset: 7).nextOffset == nil)
    #expect(try await ledger(records: store).snapshot().records.count == 8)
  }

  // @use-case:end registry.ledger.pages-bound-and-traverse-a-snapshot#unit-tests.traversal-and-stable-capture

  // @use-case:registry.ledger.pages-bound-and-traverse-a-snapshot#unit-tests.invalid-bounds
  @Test func `invalid bounds`() throws {
    let view = LedgerSnapshot(records: [], refusals: [])
    for limit in [0, -1, Int.min] {
      #expect(throws: LedgerFailure.invalidLimit) { try view.page(limit: limit) }
    }
    for offset in [-1, 1, Int.max] {
      #expect(throws: LedgerFailure.invalidOffset) { try view.page(offset: offset) }
    }
    #expect(try view.page().records.isEmpty)
    #expect(try view.page().nextOffset == nil)
  }

  // @use-case:end registry.ledger.pages-bound-and-traverse-a-snapshot#unit-tests.invalid-bounds

  // @use-case:registry.ledger.pages-bound-and-traverse-a-snapshot#unit-tests.large-inventory
  @Test(.soak) func `large inventory`() async throws {
    let store = MemoryRecordStore()
    for seed in 1 ... 10000 {
      var record = RecordStage.record(RecordStage.mint(seed: UInt64(seed)))
      record.tags = ["load", "load"]
      try await store.create(record)
    }
    let view = try await ledger(records: store).snapshot()
    var count = 0
    var offset = 0
    repeat {
      let page = try view.page(offset: offset, limit: 31)
      count += page.records.count
      guard let next = page.nextOffset else { break }
      offset = next
    } while offset < 20000
    #expect(count == 10000)
    #expect(view.summary.total == 10000)
    #expect(view.currentTags == [LedgerTag(value: "load", workers: 10000)])
  }
  // @use-case:end registry.ledger.pages-bound-and-traverse-a-snapshot#unit-tests.large-inventory
}
