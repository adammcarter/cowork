import CoworkContract
import CoworkRecords
import Foundation

/// `RecordStoring` that notes every ending as it is written.
///
/// The rule it exists for is a rule about order — every ending claimed and made
/// durable BEFORE any worker is signalled — and neither half of that is visible
/// in the final state of a record. Everything else is the memory store's, so a
/// suite reading through this reads the same answers.
public actor MockJournalledRecords: RecordStoring {
  public let records: MemoryRecordStore
  private let journal: DaemonJournal
  /// Each completion written, counted by dispatch, so a test can wait for one.
  private let completions = Tally()

  public init(records: MemoryRecordStore, journal: DaemonJournal) {
    self.records = records
    self.journal = journal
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

  public func inventory() async throws(RecordStoreFailure) -> RecordInventory {
    // Through the protocol, so the memory store's own inventory answers: called
    // on the actor by name from async code, the extension's default would.
    try await (records as any RecordStoring).inventory()
  }

  public func recordTeardown(
    _ id: DispatchID,
    stdout: Data,
    stderr: Data,
  ) async throws(RecordStoreFailure) {
    try await records.recordTeardown(id, stdout: stdout, stderr: stderr)
  }

  public func end(_ id: DispatchID, with ending: Ending) async throws(RecordStoreFailure) {
    await journal.note("end \(id.value)")
    try await records.end(id, with: ending)
  }

  public func complete(
    _ id: DispatchID, with completion: Completion,
  ) async throws(RecordStoreFailure) {
    try await records.complete(id, with: completion)
    completions.add(id.value)
  }

  /// Returns once `id`'s completion has been written, or on cancellation.
  public func completed(_ id: DispatchID) async {
    await completions.reach(id.value, 1)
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

  public func continueWith(
    _ continuation: String, for id: DispatchID,
  ) async throws(RecordStoreFailure) {
    try await records.continueWith(continuation, for: id)
  }

  public func recordProcess(
    _ pid: Int32,
    startedAt: ProcessStartTime?,
    for id: DispatchID,
  ) async throws(RecordStoreFailure) {
    try await records.recordProcess(pid, startedAt: startedAt, for: id)
  }

  public func recordProcess(
    _ pid: Int32,
    startedAt: ProcessStartTime?,
    launchDeadline: Date?,
    for id: DispatchID,
  ) async throws(RecordStoreFailure) {
    try await records.recordProcess(
      pid,
      startedAt: startedAt,
      launchDeadline: launchDeadline,
      for: id,
    )
  }

  public func list() async throws(RecordStoreFailure) -> [Record] {
    await journal.note("list")
    return await records.list()
  }

  public func remove(_ id: DispatchID) async throws(RecordStoreFailure) {
    try await records.remove(id)
  }
}
