import CoworkContract
import CoworkRecords

/// A readable inventory whose individual record reads fail during settlement.
public struct MockReadRefusingRecords: RecordStoring {
  private let records: any RecordStoring
  private let reason: String

  public init(
    _ records: any RecordStoring,
    saying reason: String = "read refused",
  ) {
    self.records = records
    self.reason = reason
  }

  public func converse(
    _ id: DispatchID, _ command: ConversationCommand,
  ) async throws(ConversationFailure) -> ConversationJournal {
    try await records.converse(id, command)
  }

  public func read(_ id: DispatchID) throws(RecordStoreFailure) -> Record? {
    throw .unreadable(id, reason)
  }

  public func create(_ record: Record) async throws(RecordStoreFailure) {
    try await records.create(record)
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
  ) async throws(RecordStoreFailure) {
    try await records.recordProcess(pid, startedAt: startedAt, for: id)
  }

  public func list() async throws(RecordStoreFailure) -> [Record] {
    try await records.list()
  }

  public func remove(_ id: DispatchID) async throws(RecordStoreFailure) {
    try await records.remove(id)
  }
}
