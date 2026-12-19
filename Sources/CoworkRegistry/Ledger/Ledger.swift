import CoworkContract
import CoworkRecords
import Foundation

struct Ledger: LedgerReading {
  let records: any RecordStoring

  func read(_ id: DispatchID) async throws(RecordStoreFailure) -> Record? {
    try await records.read(id)
  }

  func cursorSecret() async throws(RecordStoreFailure) -> Data {
    try await records.cursorSecret()
  }

  func candidates(
    after: RecordKey?,
    limit: Int,
  ) async throws(RecordStoreFailure) -> RecordCandidates {
    try await records.candidates(after: after, limit: limit)
  }

  func inventory() async throws(RecordStoreFailure) -> RecordInventory {
    try await records.inventory()
  }
}
