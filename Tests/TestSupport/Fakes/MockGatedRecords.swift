import CoworkContract
import CoworkRecords
import Foundation

/// A store whose reads of one dispatch can be held at a gate, over any other.
///
/// A registry wait parks its ticket and only THEN reads the record, so a reader
/// standing at this gate proves its wait is already parked. That turns "is the
/// wait registered yet?" from something to poll into something to wait on, and
/// the held read keeps the registry's own re-read from muddying the count.
public actor MockGatedRecords: RecordStoring, Changing {
  public nonisolated let changes = Tally()
  /// Every read that has reached a shut gate, ever: never goes down, so a
  /// test waits for the next one to arrive rather than for a room to empty.
  public private(set) var arrived = 0 {
    didSet { changes.add("changed") }
  }

  /// Endings written through this store, counted once each is durable.
  public private(set) var endings = 0 {
    didSet { changes.add("changed") }
  }

  /// Dispatches whose completion was written through this store, each once
  /// it is durable.
  public private(set) var completed: Set<DispatchID> = [] {
    didSet { changes.add("changed") }
  }

  private let records: any RecordStoring
  private var shut: DispatchID?
  private var holding: [CheckedContinuation<Void, Never>] = []

  public init(_ records: any RecordStoring) {
    self.records = records
  }

  public nonisolated var workspaceRoot: URL? {
    records.workspaceRoot
  }

  public nonisolated func recordDirectory(for id: DispatchID) -> URL? {
    records.recordDirectory(for: id)
  }

  public nonisolated func standingDirectory(for id: DispatchID) -> URL? {
    records.standingDirectory(for: id)
  }

  /// Holds every read of `id` from now until `open()`.
  public func shut(_ id: DispatchID) {
    shut = id
  }

  /// Lets every held read through and holds no more.
  public func open() {
    shut = nil
    let leaving = holding
    holding = []
    for reader in leaving {
      reader.resume()
    }
  }

  public func read(_ id: DispatchID) async throws(RecordStoreFailure) -> Record? {
    if shut == id {
      arrived += 1
      await withCheckedContinuation { holding.append($0) }
    }
    return try await records.read(id)
  }

  public func converse(
    _ id: DispatchID, _ command: ConversationCommand,
  ) async throws(ConversationFailure) -> ConversationJournal {
    try await records.converse(id, command)
  }

  public func create(_ record: Record) async throws(RecordStoreFailure) {
    try await records.create(record)
  }

  public func recordTeardown(
    _ id: DispatchID,
    stdout: Data,
    stderr: Data,
  ) async throws(RecordStoreFailure) {
    try await records.recordTeardown(id, stdout: stdout, stderr: stderr)
  }

  public func end(_ id: DispatchID, with ending: Ending) async throws(RecordStoreFailure) {
    try await records.end(id, with: ending)
    endings += 1
  }

  public func complete(
    _ id: DispatchID, with completion: Completion,
  ) async throws(RecordStoreFailure) {
    try await records.complete(id, with: completion)
    completed.insert(id)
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

  public func recordIsolatedHome(
    _ home: IsolatedHomeLease,
    for id: DispatchID,
  ) async throws(RecordStoreFailure) {
    try await records.recordIsolatedHome(home, for: id)
  }

  public func continueWith(
    _ continuation: String, for id: DispatchID,
  ) async throws(RecordStoreFailure) {
    try await records.continueWith(continuation, for: id)
  }

  public func authoriseLaunch(for id: DispatchID) async throws(RecordStoreFailure) -> Bool {
    try await records.authoriseLaunch(for: id)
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
    try await records.list()
  }

  public func inventory() async throws(RecordStoreFailure) -> RecordInventory {
    try await records.inventory()
  }

  public func candidates(
    after key: RecordKey?,
    limit: Int,
  ) async throws(RecordStoreFailure) -> RecordCandidates {
    try await records.candidates(after: key, limit: limit)
  }

  public func cursorSecret() async throws(RecordStoreFailure) -> Data {
    try await records.cursorSecret()
  }

  public func remove(_ id: DispatchID) async throws(RecordStoreFailure) {
    try await records.remove(id)
  }
}
