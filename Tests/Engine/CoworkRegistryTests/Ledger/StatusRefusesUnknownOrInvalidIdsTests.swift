//: @use-case:registry.ledger.status_refuses_unknown_or_invalid_ids
import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

@Suite("registry.ledger.status_refuses_unknown_or_invalid_ids")
struct StatusRefusesUnknownOrInvalidIdsTests {
  @Test(arguments: [
    "",
    "../record",
    "/tmp/record",
    "d_\n",
    "é",
    String(repeating: "x", count: 10000),
  ])
  func malformed(value: String) async {
    let reader = ledger(records: MemoryRecordStore())
    await #expect(throws: LedgerFailure.invalidID) { try await reader.status(value) }
  }

  @Test func absent() async {
    let id = WaitStage.mint()
    let reader = ledger(records: MemoryRecordStore())
    await #expect(throws: LedgerFailure.notFound(id)) { try await reader.status(id.value) }
  }

  @Test(.soak) func `invalid reads never reach storage`() async {
    let store = MemoryRecordStore()
    let reader = ledger(records: store)
    for _ in 0 ..< 1000 {
      await #expect(throws: LedgerFailure.invalidID) { try await reader.status("../escape") }
    }
    #expect(await store.readCalls == 0)
    #expect(await store.list().isEmpty)
  }
}

//: @use-case:end registry.ledger.status_refuses_unknown_or_invalid_ids
