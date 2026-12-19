import CoworkContract
import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

@Suite("registry.ledger.session-views-survive-fresh-readers")
struct SessionViewsSurviveFreshReadersTests {
  // @use-case:registry.ledger.session-views-survive-fresh-readers#unit-tests.durable-scope
  @Test func `durable scope`() async throws {
    let root = try TemporaryRoot()
    let store: any RecordStoring = FileRecordStore(root: root.url)
    let sessions = ["", "s_1", "é", "e\u{301}"]
    for (index, session) in sessions.enumerated() {
      let record = Record(
        id: RecordStage.mint(seed: UInt64(index + 1)),
        backend: "c",
        intent: "",
        origin: Origin(session: session),
        startedAt: Date(timeIntervalSince1970: 0),
      )
      try await store.create(record)
      if index == 1 {
        try await store.end(record.id, with: Ending(state: .lost, at: record.startedAt))
      }
    }
    let reader = ledger(records: FileRecordStore(root: root.url))
    #expect(try await reader.snapshot().records.count == 4)
    for session in sessions {
      let view = try await reader.snapshot(LedgerFilter(session: session))
      #expect(view.records.count == 1)
      #expect(view.records.first?.origin.session.utf8.elementsEqual(session.utf8) == true)
    }
    #expect(try await reader.snapshot(LedgerFilter(session: "absent")).records.isEmpty)
  }

  // @use-case:end registry.ledger.session-views-survive-fresh-readers#unit-tests.durable-scope

  // @use-case:registry.ledger.session-views-survive-fresh-readers#unit-tests.fresh-views-see-admissions
  @Test(.soak) func `fresh views see admissions`() async throws {
    let store = MemoryRecordStore()
    for seed in 1 ... 200 {
      try await store.create(RecordStage.record(RecordStage.mint(seed: UInt64(seed))))
      let view = try await ledger(records: store).snapshot(LedgerFilter(session: "s_1"))
      #expect(view.records.count == seed)
    }
  }
  // @use-case:end registry.ledger.session-views-survive-fresh-readers#unit-tests.fresh-views-see-admissions
}
