import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

@Suite("registry.ledger.current-tags-count-each-running-dispatch-once")
struct CurrentTagsCountEachRunningDispatchOnceTests {
  // @use-case:registry.ledger.current-tags-count-each-running-dispatch-once#unit-tests.exact-distinct-running-labels
  @Test func `exact distinct running labels`() async throws {
    let store = MemoryRecordStore()
    for seed in 1 ... 4 {
      var record = WaitStage.record(WaitStage.mint(seed: UInt64(seed)))
      record.tags = ["group", "group", "é", "e\u{301}"]
      if seed == 3 {
        record.ending = Ending(state: .lost, at: record.startedAt)
      }
      if seed == 4 {
        record.tags = nil
      }
      try await store.create(record)
    }
    let view = try await ledger(records: store).snapshot()
    let tags = view.currentTags
    #expect(tags.count == 3)
    #expect(tags.map(\.workers) == [2, 2, 2])
    #expect(tags.map { Array($0.value.utf8) } == [
      Array("e\u{301}".utf8),
      Array("group".utf8),
      Array("é".utf8),
    ])
    #expect(try await ledger(records: store).snapshot(LedgerFilter(session: "other")).currentTags
      .isEmpty)
  }

  // @use-case:end registry.ledger.current-tags-count-each-running-dispatch-once#unit-tests.exact-distinct-running-labels

  // @use-case:registry.ledger.current-tags-count-each-running-dispatch-once#unit-tests.empty-tags
  @Test func `empty tags`() async throws {
    let store = MemoryRecordStore()
    var record = WaitStage.record(WaitStage.mint())
    record.tags = []
    try await store.create(record)
    #expect(try await ledger(records: store).snapshot().currentTags.isEmpty)
  }

  // @use-case:end registry.ledger.current-tags-count-each-running-dispatch-once#unit-tests.empty-tags

  // @use-case:registry.ledger.current-tags-count-each-running-dispatch-once#unit-tests.many-tags
  @Test(.soak) func `many tags`() async throws {
    let store = MemoryRecordStore()
    for seed in 1 ... 2000 {
      var record = WaitStage.record(WaitStage.mint(seed: UInt64(seed)))
      record.tags = ["shared", "shared", String(seed)]
      try await store.create(record)
    }
    let tags = try await ledger(records: store).snapshot().currentTags
    #expect(tags.count == 2001)
    #expect(tags.first(where: { $0.value == "shared" })?.workers == 2000)
    #expect(tags.filter { $0.value != "shared" }.allSatisfy { $0.workers == 1 })
  }
  // @use-case:end registry.ledger.current-tags-count-each-running-dispatch-once#unit-tests.many-tags
}
