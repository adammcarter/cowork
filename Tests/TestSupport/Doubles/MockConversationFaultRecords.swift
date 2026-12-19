import CoworkContract
import CoworkRecords

/// Refuses one conversation persistence boundary while leaving settlement writable.
public struct MockConversationFaultRecords: RecordStoring {
  private let turn: Bool
  private let records: any RecordStoring

  public init(_ records: any RecordStoring, turn: Bool = false) {
    self.turn = turn
    self.records = records
  }

  public func converse(
    _ id: DispatchID, _ command: ConversationCommand,
  ) async throws(ConversationFailure) -> ConversationJournal {
    if turn, case .awaitTurn = command {
      throw .storage(.unwritable(id, "turn refused"))
    }
    return try await records.converse(id, command)
  }

  public func read(_ id: DispatchID) async throws(RecordStoreFailure) -> Record? {
    try await records.read(id)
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
    guard turn else { throw .unwritable(id, "continuation refused") }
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
