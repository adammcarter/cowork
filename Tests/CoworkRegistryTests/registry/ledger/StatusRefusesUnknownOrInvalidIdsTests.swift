import CoworkContract
import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

@Suite("registry.ledger.status-refuses-unknown-or-invalid-ids")
struct StatusRefusesUnknownOrInvalidIdsTests {
  // @use-case:registry.ledger.status-refuses-unknown-or-invalid-ids#unit-tests.malformed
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

  // @use-case:end registry.ledger.status-refuses-unknown-or-invalid-ids#unit-tests.malformed

  // @use-case:registry.ledger.status-refuses-unknown-or-invalid-ids#unit-tests.absent
  @Test func absent() async {
    let id = RecordStage.mint()
    let reader = ledger(records: MemoryRecordStore())
    await #expect(throws: LedgerFailure.notFound(id)) { try await reader.status(id.value) }
  }

  // @use-case:end registry.ledger.status-refuses-unknown-or-invalid-ids#unit-tests.absent

  // @use-case:registry.ledger.status-refuses-unknown-or-invalid-ids#unit-tests.invalid-reads-never-reach-storage
  @Test(.soak) func `invalid reads never reach storage`() async {
    let store = MemoryRecordStore()
    let reader = ledger(records: store)
    for _ in 0 ..< 1000 {
      await #expect(throws: LedgerFailure.invalidID) { try await reader.status("../escape") }
    }
    #expect(await store.readCalls == 0)
    #expect(await store.list().isEmpty)
  }
  // @use-case:end registry.ledger.status-refuses-unknown-or-invalid-ids#unit-tests.invalid-reads-never-reach-storage
}
