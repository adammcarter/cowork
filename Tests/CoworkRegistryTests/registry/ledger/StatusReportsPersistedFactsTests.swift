import CoworkContract
import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

@Suite("registry.ledger.status-reports-persisted-facts")
struct StatusReportsPersistedFactsTests {
  // @use-case:registry.ledger.status-reports-persisted-facts#unit-tests.facts
  @Test(arguments: DispatchState.allCases)
  func facts(state: DispatchState) async throws {
    let store = MemoryRecordStore()
    let id = RecordStage.mint()
    var record = RecordStage.record(id)
    record.continuation = ""
    if state.isEnding {
      record.ending = Ending(state: state, at: record.startedAt, exitStatus: 7, reason: "")
      record.settlementFault = "seal failed"
    }
    try await store.create(record)
    let reader: any LedgerReading = ledger(records: store)
    #expect(try await reader.status(id.value) == record)
    if state.isEnding {
      try await store.complete(id, with: Completion(at: record.startedAt, processObserved: false))
      let completed = try await reader.status(id.value)
      #expect(completed.state == state)
      #expect(completed.completion?.processObserved == false)
      #expect(completed.settlementFault == nil)
    }
  }

  // @use-case:end registry.ledger.status-reports-persisted-facts#unit-tests.facts

  // @use-case:registry.ledger.status-reports-persisted-facts#unit-tests.reads-do-not-mutate
  @Test func `reads do not mutate`() async throws {
    let records = MemoryRecordStore()
    let id = RecordStage.mint()
    try await records.create(RecordStage.record(id))
    let before = await records.read(id)
    let reader: any LedgerReading = records
    for _ in 0 ..< 3 {
      _ = try await reader.status(id.value)
      _ = try await reader.snapshot()
    }
    #expect(await records.read(id) == before)
  }

  // @use-case:end registry.ledger.status-reports-persisted-facts#unit-tests.reads-do-not-mutate

  // @use-case:registry.ledger.status-reports-persisted-facts#unit-tests.concurrent-reads
  @Test(.soak) func `concurrent reads`() async throws {
    let store = MemoryRecordStore()
    let record = RecordStage.record(RecordStage.mint())
    try await store.create(record)
    let reader = ledger(records: store)
    try await withThrowingTaskGroup(of: Record.self) { group in
      for _ in 0 ..< 1000 {
        group.addTask { try await reader.status(record.id.value) }
      }
      for try await result in group {
        #expect(result == record)
      }
    }
    #expect(await store.read(record.id) == record)
  }
  // @use-case:end registry.ledger.status-reports-persisted-facts#unit-tests.concurrent-reads
}
