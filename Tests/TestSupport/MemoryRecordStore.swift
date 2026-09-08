import CoworkRecords

/// `RecordStoring` in memory: the adopter every suite above Records uses, so
/// nothing above ever touches a directory. Same refusals as the file store, and
/// the contract suite proves it.
public actor MemoryRecordStore: RecordStoring {
  private var records: [DispatchID: Record] = [:]

  public init() {}

  public func create(_ record: Record) throws(RecordStoreFailure) {
    guard records[record.id] == nil else { throw .alreadyExists(record.id) }
    records[record.id] = record
  }

  public func read(_ id: DispatchID) -> Record? {
    records[id]
  }

  public func end(_ id: DispatchID, with ending: Ending) throws(RecordStoreFailure) {
    guard var record = records[id] else { throw .notFound(id) }
    guard record.ending == nil else { throw .alreadyEnded(id) }
    record.ending = ending
    records[id] = record
  }

  public func continueWith(_ continuation: String, for id: DispatchID) throws(RecordStoreFailure) {
    guard var record = records[id] else { throw .notFound(id) }
    record.continuation = continuation
    records[id] = record
  }

  public func recordProcess(
    _ pid: Int32,
    startedAt: ProcessStartTime?,
    for id: DispatchID,
  ) throws(RecordStoreFailure) {
    guard var record = records[id] else { throw .notFound(id) }
    record.pid = pid
    record.processStartTime = startedAt
    records[id] = record
  }

  public func list() -> [Record] {
    records.values.sorted { ($0.startedAt, $0.id.value) < ($1.startedAt, $1.id.value) }
  }

  public func remove(_ id: DispatchID) throws(RecordStoreFailure) {
    guard let record = records[id] else { throw .notFound(id) }
    guard record.ending != nil else { throw .stillRunning(id) }
    records[id] = nil
  }
}
