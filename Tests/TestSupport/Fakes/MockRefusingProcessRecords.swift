import CoworkContract
import CoworkRecords

public struct MockRefusingProcessRecords: RecordStoring {
  public let records: MemoryRecordStore
  public init(records: MemoryRecordStore) {
    self.records = records
  }

  public func converse(
    _ id: DispatchID, _ command: ConversationCommand,
  ) async throws(ConversationFailure) -> ConversationJournal {
    try await records.converse(id, command)
  }

  public func create(_ record: Record) async throws(RecordStoreFailure) {
    try await records.create(record)
  }

  public func read(_ id: DispatchID) async throws(RecordStoreFailure) -> Record? {
    await records.read(id)
  }

  public func end(_ id: DispatchID, with ending: Ending) async throws(RecordStoreFailure) {
    try await records.end(id, with: ending)
  }

  public func complete(
    _ id: DispatchID, with completion: Completion,
  ) async throws(RecordStoreFailure) {
    try await records.complete(id, with: completion)
  }

  public func plan(_ file: LaunchFile, for id: DispatchID) async throws(RecordStoreFailure) {
    try await records.plan(file, for: id)
  }

  public func fault(
    _ id: DispatchID,
    because word: String,
    detail: String?,
  ) async throws(RecordStoreFailure) {
    try await records.fault(id, because: word, detail: detail)
  }

  public func continueWith(_ value: String, for id: DispatchID) async throws(RecordStoreFailure) {
    try await records.continueWith(value, for: id)
  }

  public func recordProcess(
    _ pid: Int32,
    startedAt: ProcessStartTime?,
    for id: DispatchID,
  ) throws(RecordStoreFailure) {
    throw .unwritable(id, "pid persistence refused")
  }

  public func list() async throws(RecordStoreFailure) -> [Record] {
    await records.list()
  }

  public func remove(_ id: DispatchID) async throws(RecordStoreFailure) {
    try await records.remove(id)
  }
}
