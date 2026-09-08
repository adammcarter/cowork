//: @use-case:registry.adoption.recovery_keeps_named_record_refusals
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("registry.adoption.recovery_keeps_named_record_refusals")
struct RecoveryKeepsNamedRecordRefusalsTests {
  @Test(arguments: [
    0,
    1,
    8,
  ]) func `damaged neighbors`(count: Int) async throws {
    let records = MemoryRecordStore()
    let good = WaitStage.record(WaitStage.mint())
    try await records.create(good)
    let failures = (0 ..< count).map {
      RecordStoreFailure.unreadable(WaitStage.mint(seed: UInt64($0 + 2)), "damaged")
    }
    await records.refuseInventory(failures)
    let reader: any LedgerReading = records
    for _ in 0 ..< 3 {
      let view = try await reader.adoption(session: "s_1")
      #expect(view.ledger.records == [good])
      #expect(view.ledger.refusals == failures)
    }
  }

  @Test func `root failure is not empty`() async throws {
    let records = MemoryRecordStore()
    let reader: any LedgerReading = ledger(records: records)
    #expect(try await reader.adoption(session: "s_1").ledger.records.isEmpty)
    let failure = RecordStoreFailure.unreadable(WaitStage.mint(), "root refused")
    await records.failInventory(failure)
    await #expect(throws: failure) {
      _ = try await reader.adoption(session: "s_1")
    }
  }

  @Test(arguments: [
    "",
    "../escape",
    "x/y",
    "\u{0}",
    "é",
    String(repeating: "a", count: 10000),
  ])
  func `hostile I ds`(value: String) async throws {
    let records = MemoryRecordStore()
    let reader: any LedgerReading = records
    await #expect(throws: LedgerFailure.invalidID) { _ = try await reader.status(value) }
    #expect(await records.readCalls == 0)
    #expect(DispatchID(value) == nil)
  }

  @Test func `unknown ID`() async {
    let records = MemoryRecordStore()
    let reader: any LedgerReading = records
    let id = WaitStage.mint()
    await #expect(throws: LedgerFailure.notFound(id)) { _ = try await reader.status(id.value) }
  }

  @Test(.soak) func `repeated damage`() async throws {
    try await `damaged neighbors`(count: 1000)
  }
}

//: @use-case:end registry.adoption.recovery_keeps_named_record_refusals
