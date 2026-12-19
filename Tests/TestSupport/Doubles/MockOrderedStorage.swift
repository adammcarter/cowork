import CoworkContract
import CoworkRecords
import Foundation

/// Records the order of `end` and `seal` across a record store and an output
/// store, delegating to memory stores for the rest.
public actor MockOrderedStorage: RecordStoring, OutputStoring {
  public private(set) var order: [String] = []
  private let records: MemoryRecordStore
  private let output: MemoryOutputStore
  private let id: DispatchID

  public init(records: MemoryRecordStore, output: MemoryOutputStore, id: DispatchID) {
    self.records = records
    self.output = output
    self.id = id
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
    order.append("end")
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

  public func continueWith(_ c: String, for id: DispatchID) async throws(RecordStoreFailure) {
    try await records.continueWith(
      c,
      for: id,
    )
  }

  public func recordProcess(
    _ pid: Int32,
    startedAt: ProcessStartTime?,
    for id: DispatchID,
  ) async throws(RecordStoreFailure) {
    try await records.recordProcess(pid, startedAt: startedAt, for: id)
  }

  public func list() async throws(RecordStoreFailure) -> [Record] {
    await records.list()
  }

  public func remove(_ id: DispatchID) async throws(RecordStoreFailure) {
    try await records.remove(id)
  }

  public func append(
    _ data: Data,
    to stream: WorkerStream,
    of id: DispatchID,
  ) async throws(OutputStoreFailure) {
    try await output.append(data, to: stream, of: id)
  }

  public func read(
    _ stream: WorkerStream,
    of id: DispatchID,
  ) async throws(OutputStoreFailure) -> CapturedOutput {
    await output.read(stream, of: id)
  }

  public func read(
    _ stream: WorkerStream,
    of id: DispatchID,
    from offset: Int,
    maximumBytes: Int,
  ) async -> Data {
    await output.read(stream, of: id, from: offset, maximumBytes: maximumBytes)
  }

  public func seal(_ id: DispatchID) async throws(OutputStoreFailure) {
    order.append("seal")
    try await output.seal(id)
  }

  public func sealedBytes() async throws(OutputStoreFailure) -> Int {
    await output.sealedBytes()
  }

  public func sweepSealed() async throws(OutputStoreFailure) -> [DispatchID] {
    await output.sweepSealed()
  }
}
