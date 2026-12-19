import CoworkContract
import CoworkRecords
import CoworkRegistry
import Foundation

/// `RecordStoring` in memory: the adopter every suite above Records uses, so
/// nothing above ever touches a directory. Same refusals as the file store, and
/// the contract suite proves it.
public actor MemoryRecordStore: RecordStoring, LedgerReading, Changing {
  public nonisolated let changes = Tally()
  public private(set) var readCalls = 0
  private var records: [DispatchID: Record] = [:] {
    didSet { changes.add("changed") }
  }

  private var inventoryRefusals: [RecordStoreFailure] = []
  private var inventoryFailure: RecordStoreFailure?

  public init() {}

  public func failInventory(_ failure: RecordStoreFailure?) {
    inventoryFailure = failure
  }

  public func refuseInventory(_ refusals: [RecordStoreFailure]) {
    inventoryRefusals = refusals
  }

  public func inventory() throws(RecordStoreFailure) -> RecordInventory {
    if let inventoryFailure {
      throw inventoryFailure
    }
    return RecordInventory(records: list(), refusals: inventoryRefusals)
  }

  public func create(_ record: Record) throws(RecordStoreFailure) {
    guard records[record.id] == nil else { throw .alreadyExists(record.id) }
    records[record.id] = record
  }

  public func read(_ id: DispatchID) -> Record? {
    readCalls += 1
    return records[id]
  }

  public func converse(
    _ id: DispatchID, _ command: ConversationCommand,
  ) throws(ConversationFailure) -> ConversationJournal {
    try command.validate()
    guard var record = records[id] else { throw .unknown }
    let journal = try ConversationMutation.apply(command, to: &record)
    records[id] = record
    return journal
  }

  public private(set) var teardownOutput: [DispatchID: [Data]] = [:]
  public func recordTeardown(
    _ id: DispatchID,
    stdout: Data,
    stderr: Data,
  ) async throws(RecordStoreFailure) {
    guard let record = records[id] else { throw .notFound(id) }
    guard record.completion == nil else { throw .alreadyCompleted(id) }
    teardownOutput[id] = [stdout, stderr]
  }

  public func end(_ id: DispatchID, with ending: Ending) throws(RecordStoreFailure) {
    guard var record = records[id] else { throw .notFound(id) }
    guard record.ending == nil else { throw .alreadyEnded(id) }
    record.ending = record.declaredEnding(ending)
    records[id] = record
  }

  public func complete(
    _ id: DispatchID, with completion: Completion,
  ) throws(RecordStoreFailure) {
    guard var record = records[id] else { throw .notFound(id) }
    guard record.ending != nil else { throw .stillRunning(id) }
    guard record.completion == nil else { throw .alreadyCompleted(id) }
    record.completion = completion
    record.settlementFault = nil
    record.settlementFaultDetail = nil
    records[id] = record
  }

  public func plan(_ file: LaunchFile, for id: DispatchID) throws(RecordStoreFailure) {
    guard var record = records[id] else { throw .notFound(id) }
    guard record.ending == nil else { throw .alreadyEnded(id) }
    record.launchFiles = (record.launchFiles ?? []) + [file]
    records[id] = record
  }

  public func fault(
    _ id: DispatchID,
    because word: String,
    detail: String?,
  ) throws(RecordStoreFailure) {
    guard var record = records[id] else { throw .notFound(id) }
    guard record.completion == nil else { throw .alreadyCompleted(id) }
    record.settlementFault = word
    record.settlementFaultDetail = detail
    records[id] = record
  }

  public func recordIsolatedHome(_ home: IsolatedHomeLease, for id: DispatchID)
    throws(RecordStoreFailure)
  {
    guard var record = records[id] else { throw .notFound(id) }
    guard record.ending == nil else { throw .alreadyEnded(id) }
    guard record.launchFacts != nil else { throw .unwritable(id, "launch facts unavailable") }
    record.launchFacts?.isolatedHome = home
    records[id] = record
  }

  public func continueWith(_ continuation: String, for id: DispatchID) throws(RecordStoreFailure) {
    guard var record = records[id] else { throw .notFound(id) }
    record.continuation = continuation
    records[id] = record
  }

  public func authoriseLaunch(for id: DispatchID) throws(RecordStoreFailure) -> Bool {
    guard var record = records[id] else { throw .notFound(id) }
    guard record.ending == nil else { throw .alreadyEnded(id) }
    guard record.launchAuthorisedAt == nil, record.pid == nil else { return false }
    record.launchAuthorisedAt = Date()
    records[id] = record
    return true
  }

  public func recordProcess(
    _ pid: Int32,
    startedAt: ProcessStartTime?,
    for id: DispatchID,
  ) throws(RecordStoreFailure) {
    try recordProcess(pid, startedAt: startedAt, launchDeadline: nil, for: id)
  }

  public func recordProcess(
    _ pid: Int32,
    startedAt: ProcessStartTime?,
    launchDeadline: Date?,
    for id: DispatchID,
  ) throws(RecordStoreFailure) {
    guard var record = records[id] else { throw .notFound(id) }
    record.pid = pid
    record.processStartTime = startedAt
    record.launchDeadline = record.launchDeadline ?? launchDeadline
    records[id] = record
  }

  public func list() -> [Record] {
    records.values.sorted { ($0.startedAt, $0.id.value) < ($1.startedAt, $1.id.value) }
  }

  public func remove(_ id: DispatchID) throws(RecordStoreFailure) {
    guard let record = records[id] else { throw .notFound(id) }
    guard record.ending != nil else { throw .stillRunning(id) }
    guard record.completion != nil else { throw .uncompleted(id) }
    records[id] = nil
  }
}
