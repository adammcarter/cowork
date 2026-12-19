import CoworkContract
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("registry.adoption.recovery-preserves-lost-and-unproven-evidence")
struct RecoveryPreservesLostAndUnprovenEvidenceTests {
  // @use-case:registry.adoption.recovery-preserves-lost-and-unproven-evidence#unit-tests.exact-evidence
  // Nil is deliberately distinct from both proven and unproven Completion.
  // swiftlint:disable discouraged_optional_boolean
  @Test(arguments: DispatchState.allCases.filter(\.isEnding), [
    nil,
    false,
    true,
  ] as [Bool?])
  func `exact evidence`(state: DispatchState, observed: Bool?) async throws {
    let records = MemoryRecordStore()
    var record = RecordStage.record(RecordStage.mint())
    record.ending = Ending(state: state, at: record.startedAt, reason: "original reason")
    record.completion = observed.map {
      Completion(at: record.startedAt, processObserved: $0, notes: [
        "unproven",
        "",
        "second",
      ])
    }
    record.settlementFault = observed == nil ? "seal failed" : nil
    try await records.create(record)
    let reader: any LedgerReading = ledger(records: records)
    let view = try await reader.adoption(session: "s_1", resuming: [])
    #expect(view.ledger.records == [record])
    #expect(view.ledger.records.first?.completion?.processObserved == observed)
  }

  // @use-case:end registry.adoption.recovery-preserves-lost-and-unproven-evidence#unit-tests.exact-evidence

  // swiftlint:enable discouraged_optional_boolean

  // @use-case:registry.adoption.recovery-preserves-lost-and-unproven-evidence#unit-tests.empty-completion-notes-remain-empty
  @Test func `empty completion notes remain empty`() async throws {
    let records = MemoryRecordStore()
    var record = RecordStage.record(RecordStage.mint())
    record.ending = Ending(state: .lost, at: record.startedAt)
    record.completion = Completion(at: record.startedAt, processObserved: false, notes: [])
    try await records.create(record)
    let view = try await ledger(records: records).adoption(session: "s_1")
    #expect(view.ledger.records == [record])
    #expect(view.daemonNotes.isEmpty)
  }

  // @use-case:end registry.adoption.recovery-preserves-lost-and-unproven-evidence#unit-tests.empty-completion-notes-remain-empty

  // @use-case:registry.adoption.recovery-preserves-lost-and-unproven-evidence#unit-tests.fresh-readers-preserve-mixed-records
  @Test(.soak) func `fresh readers preserve mixed records`() async throws {
    let records = MemoryRecordStore()
    for seed in 0 ..< 100 {
      var record = RecordStage.record(RecordStage.mint(seed: UInt64(seed)))
      if seed % 2 == 0 {
        record.ending = Ending(state: .lost, at: record.startedAt)
      }
      if seed % 4 == 0 {
        record.completion = Completion(at: record.startedAt, processObserved: false)
      }
      try await records.create(record)
    }
    let expected = await records.list()
    for _ in 0 ..< 100 {
      let view = try await ledger(records: records).adoption(session: "s_1")
      #expect(view.ledger.records == expected)
    }
  }
  // @use-case:end registry.adoption.recovery-preserves-lost-and-unproven-evidence#unit-tests.fresh-readers-preserve-mixed-records
}
