import CoworkContract
import CoworkRecords
import Foundation

/// The predecessor's I/O view. Its checkpoint is held throughout the successor
/// proof. Once abandoned, even a late predecessor continuation cannot mutate disk.
public actor MockInterruptedStorage: RecordStoring, OutputStoring {
  public nonisolated let cut = MockHeldStorage()
  private let records: any RecordStoring
  private let output: any OutputStoring
  public private(set) var alive = true

  public init(records: any RecordStoring, output: any OutputStoring) {
    self.records = records
    self.output = output
  }

  public func converse(
    _ id: DispatchID, _ command: ConversationCommand,
  ) async throws(ConversationFailure) -> ConversationJournal {
    try await records.converse(id, command)
  }

  public func abandon() {
    alive = false
  }

  public func create(_ record: Record) async throws(RecordStoreFailure) {
    try check(record.id)
    try await records.create(record)
  }

  public func read(_ id: DispatchID) async throws(RecordStoreFailure) -> Record? {
    try await records.read(id)
  }

  public func end(_ id: DispatchID, with ending: Ending) async throws(RecordStoreFailure) {
    try check(id)
    try await records.end(id, with: ending)
    await cut.checkpoint("decision")
    try check(id)
  }

  public func complete(
    _ id: DispatchID,
    with completion: Completion,
  ) async throws(RecordStoreFailure) {
    try check(id)
    try await records.complete(id, with: completion)
  }

  public func plan(_ file: LaunchFile, for id: DispatchID) async throws(RecordStoreFailure) {
    try check(id)
    try await records.plan(file, for: id)
  }

  public func fault(
    _ id: DispatchID,
    because word: String,
    detail: String?,
  ) async throws(RecordStoreFailure) {
    try check(id)
    try await records.fault(id, because: word, detail: detail)
  }

  public func continueWith(
    _ continuation: String,
    for id: DispatchID,
  ) async throws(RecordStoreFailure) {
    try check(id)
    try await records.continueWith(continuation, for: id)
  }

  public func recordProcess(
    _ pid: Int32,
    startedAt: ProcessStartTime?,
    for id: DispatchID,
  ) async throws(RecordStoreFailure) {
    try check(id)
    try await records.recordProcess(pid, startedAt: startedAt, for: id)
  }

  public func list() async throws(RecordStoreFailure) -> [Record] {
    try await records.list()
  }

  public func remove(_ id: DispatchID) async throws(RecordStoreFailure) {
    try check(id)
    try await records.remove(id)
  }

  public func create(_ id: DispatchID) async throws(OutputStoreFailure) {
    guard alive else { throw .unwritable(id, "predecessor terminated") }
    try await output.create(id)
  }

  public func append(
    _ data: Data,
    to stream: WorkerStream,
    of id: DispatchID,
  ) async throws(OutputStoreFailure) {
    guard alive else { throw .unwritable(id, "predecessor terminated") }
    try await output.append(data, to: stream, of: id)
  }

  public func read(
    _ stream: WorkerStream,
    of id: DispatchID,
  ) async throws(OutputStoreFailure) -> CapturedOutput {
    try await output.read(stream, of: id)
  }

  public func read(
    _ stream: WorkerStream,
    of id: DispatchID,
    from offset: Int,
    maximumBytes: Int,
  ) async throws(OutputStoreFailure) -> Data {
    try await output.read(stream, of: id, from: offset, maximumBytes: maximumBytes)
  }

  public func seal(_ id: DispatchID) async throws(OutputStoreFailure) {
    await cut.checkpoint("beforeSeal")
    guard alive else { throw .unwritable(id, "predecessor terminated") }
    try await output.seal(id)
    await cut.checkpoint("afterSeal")
    guard alive else { throw .unwritable(id, "predecessor terminated") }
  }

  public func sealedBytes() async throws(OutputStoreFailure) -> Int {
    try await output
      .sealedBytes()
  }

  public func sweepSealed() async throws(OutputStoreFailure) -> [DispatchID] {
    try await output
      .sweepSealed()
  }

  private func check(_ id: DispatchID) throws(RecordStoreFailure) {
    guard alive else { throw .unwritable(id, "predecessor terminated") }
  }
}
