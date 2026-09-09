import CoworkRecords

struct Ledger: LedgerReading {
  let records: any RecordStoring

  func read(_ id: DispatchID) async throws(RecordStoreFailure) -> Record? {
    try await records.read(id)
  }

  func inventory() async throws(RecordStoreFailure) -> RecordInventory {
    try await records.inventory()
  }
}
