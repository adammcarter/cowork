import CoworkContract
import CoworkRecords

/// Reads durable history; never supervises, settles or acknowledges a worker.
public protocol LedgerReading: RecordPaging {
  func read(_ id: DispatchID) async throws(RecordStoreFailure) -> Record?
  func inventory() async throws(RecordStoreFailure) -> RecordInventory
}

public extension LedgerReading {
  /// Recover history alongside the greeting addressed to this session. This
  /// neither attaches a connection nor adopts, launches or signals a worker.
  /// Endings and Completion remain separate facts in the original records.
  func adoption(
    session: String,
    resuming: [DispatchID]? = nil,
    notes: [String] = [],
  ) async throws(RecordStoreFailure) -> AdoptionSnapshot {
    try await AdoptionSnapshot(
      ledger: snapshot(LedgerFilter(session: session)),
      reportedResuming: resuming,
      daemonNotes: notes,
    )
  }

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
