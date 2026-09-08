import CoworkRecords

/// Reads durable history; never supervises, settles or acknowledges a worker.
public protocol LedgerReading: Sendable {
  func read(_ id: DispatchID) async throws(RecordStoreFailure) -> Record?
  func inventory() async throws(RecordStoreFailure) -> RecordInventory
}

public extension LedgerReading {
  func status(_ value: String) async throws(LedgerFailure) -> Record {
    guard let id = DispatchID(value) else { throw .invalidID }
    let record: Record?
    do {
      record = try await read(id)
    } catch {
      throw .storage(error)
    }
    guard let record else { throw .notFound(id) }
    return record
  }

  func snapshot(_ filter: LedgerFilter = LedgerFilter()) async
    throws(RecordStoreFailure) -> LedgerSnapshot
  {
    let inventory = try await inventory()
    return LedgerSnapshot(
      records: inventory.records.filter(filter.matches).sorted {
        ($0.startedAt, $0.id.value) < ($1.startedAt, $1.id.value)
      },
      refusals: inventory.refusals,
    )
  }
}

/// Production construction keeps the adapter behind its capability.
public func ledger(records: any RecordStoring) -> any LedgerReading {
  Ledger(records: records)
}
