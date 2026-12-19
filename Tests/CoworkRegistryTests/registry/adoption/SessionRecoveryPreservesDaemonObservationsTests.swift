import CoworkContract
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("registry.adoption.session-recovery-preserves-daemon-observations")
struct SessionRecoveryPreservesDaemonObservationsTests {
  // @use-case:registry.adoption.session-recovery-preserves-daemon-observations#unit-tests.recovery
  @Test(arguments: [
    0,
    1,
    8,
  ])
  func recovery(count: Int) async throws {
    let records = MemoryRecordStore()
    for number in 0 ..< count {
      try await records.create(RecordStage.record(RecordStage.mint(seed: UInt64(number))))
    }
    let reader: any LedgerReading = ledger(records: records)
    let expected = await records.list()
    let ids = expected.map(\.id)
    let notes = [
      "daemon-wide warning",
      "",
      "unicode: é\nnext",
    ]
    let view = try await reader.adoption(session: "s_1", resuming: ids, notes: notes)
    #expect(view.ledger.records == expected)
    #expect(view.reportedResuming == ids)
    #expect(view.daemonNotes == notes)
    #expect(await records.list() == expected)
    let absent = try await reader.adoption(session: "s_1")
    #expect(absent.reportedResuming == nil)
    let empty = try await reader.adoption(session: "s_1", resuming: [])
    #expect(empty.reportedResuming?.isEmpty == true)
  }

  // @use-case:end registry.adoption.session-recovery-preserves-daemon-observations#unit-tests.recovery

  // @use-case:registry.adoption.session-recovery-preserves-daemon-observations#unit-tests.exact-session
  @Test func `exact session`() async throws {
    let records = MemoryRecordStore()
    let names = [
      "",
      "é",
      "e\u{301}",
      "../hostile\u{0}",
      "s_1",
    ]
    for (index, name) in names.enumerated() {
      try await records.create(Record(
        id: RecordStage.mint(seed: UInt64(index)),
        backend: "c",
        intent: "recover",
        origin: Origin(session: name),
        startedAt: Date(timeIntervalSince1970: 0),
      ))
    }
    let reader: any LedgerReading = records
    for (index, name) in names.enumerated() {
      let view = try await reader.adoption(session: name)
      #expect(view.ledger.records.map(\.id) == [RecordStage.mint(seed: UInt64(index))])
    }
  }

  // @use-case:end registry.adoption.session-recovery-preserves-daemon-observations#unit-tests.exact-session

  // @use-case:registry.adoption.session-recovery-preserves-daemon-observations#unit-tests.observations-are-not-custody
  @Test func `observations are not custody`() async throws {
    let records = MemoryRecordStore()
    var record = RecordStage.record(RecordStage.mint())
    record.pid = 123
    try await records.create(record)
    let reader: any LedgerReading = records
    let unseen = RecordStage.mint(seed: 9)
    let view = try await reader.adoption(session: "s_1", resuming: [
      unseen,
      unseen,
    ])
    #expect(view.ledger.records == [record])
    #expect(view.reportedResuming == [
      unseen,
      unseen,
    ])
    #expect(view.ledger.records.first?.completion == nil)
  }

  // @use-case:end registry.adoption.session-recovery-preserves-daemon-observations#unit-tests.observations-are-not-custody

  // @use-case:registry.adoption.session-recovery-preserves-daemon-observations#unit-tests.concurrent-recovery
  @Test(.soak) func `concurrent recovery`() async throws {
    let records = MemoryRecordStore()
    for seed in 0 ..< 1000 {
      try await records.create(RecordStage.record(RecordStage.mint(seed: UInt64(seed))))
    }
    let reader: any LedgerReading = ledger(records: records)
    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0 ..< 20 {
        group.addTask {
          let view = try await reader.adoption(session: "s_1")
          #expect(view.ledger.records.count == 1000)
        }
      }
      try await group.waitForAll()
    }
    #expect(await records.list().count == 1000)
  }
  // @use-case:end registry.adoption.session-recovery-preserves-daemon-observations#unit-tests.concurrent-recovery
}
