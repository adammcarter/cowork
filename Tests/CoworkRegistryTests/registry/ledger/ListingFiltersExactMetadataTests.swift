import CoworkContract
import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

@Suite("registry.ledger.listing-filters-exact-metadata")
struct ListingFiltersExactMetadataTests {
  // @use-case:registry.ledger.listing-filters-exact-metadata#unit-tests.conjunction-and-order
  @Test func `conjunction and order`() async throws {
    let store = MemoryRecordStore()
    let first = RecordStage.mint(seed: 1)
    let second = RecordStage.mint(seed: 2)
    var a = RecordStage.record(first)
    a.tags = ["group"]
    a.pid = 4242
    var b = RecordStage.record(second)
    b.tags = ["other"]
    b.pid = 4243
    try await store.create(b)
    try await store.create(a)
    let reader = ledger(records: store)
    let all = try await reader.snapshot()
    #expect(all.records.map(\.id) == [first, second])
    let match = try await reader.snapshot(LedgerFilter(
      id: first, state: .running, backend: "c", session: "s_1", tag: "group",
    ))
    #expect(match.records.map(\.id) == [first])
    for filter in [
      LedgerFilter(id: second, tag: "group"),
      LedgerFilter(state: .lost),
      LedgerFilter(backend: "C"),
      LedgerFilter(tag: ""),
    ] {
      #expect(try await reader.snapshot(filter).records.isEmpty)
    }
  }

  // @use-case:end registry.ledger.listing-filters-exact-metadata#unit-tests.conjunction-and-order

  // @use-case:registry.ledger.listing-filters-exact-metadata#unit-tests.exact-backend
  @Test func `exact backend`() async throws {
    let store = MemoryRecordStore()
    let record = Record(
      id: RecordStage.mint(),
      backend: "é",
      intent: "",
      origin: Origin(session: ""),
      startedAt: Date(timeIntervalSince1970: 0),
    )
    try await store.create(record)
    let reader = ledger(records: store)
    #expect(try await reader.snapshot(LedgerFilter(backend: "é")).records.count == 1)
    #expect(try await reader.snapshot(LedgerFilter(backend: "e\u{301}")).records.isEmpty)
    #expect(try await reader.snapshot(LedgerFilter(backend: "")).records.isEmpty)
  }

  // @use-case:end registry.ledger.listing-filters-exact-metadata#unit-tests.exact-backend

  // @use-case:registry.ledger.listing-filters-exact-metadata#unit-tests.selective-history
  @Test(.soak) func `selective history`() async throws {
    let store = MemoryRecordStore()
    for seed in 1 ... 2000 {
      var record = RecordStage.record(RecordStage.mint(seed: UInt64(seed)))
      record.tags = seed.isMultiple(of: 2) ? ["even"] : ["odd"]
      try await store.create(record)
    }
    let reader = ledger(records: store)
    let view = try await reader.snapshot(LedgerFilter(backend: "c", session: "s_1", tag: "even"))
    #expect(view.records.count == 1000)
    #expect(view.records.allSatisfy { $0.tags == ["even"] })
  }
  // @use-case:end registry.ledger.listing-filters-exact-metadata#unit-tests.selective-history
}
