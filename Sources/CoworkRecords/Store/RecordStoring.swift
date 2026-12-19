import CoworkContract
import Foundation

/// Where records live. One adopter writes files under a root; a test's adopter
/// keeps them in memory. Everything above Records depends on this.
public protocol RecordStoring: ConversationRecording, WorkspaceLocating, TeardownRecording,
  RecordDirectoryLocating, RecordPaging
{
  /// Writes a record that does not yet exist. Refuses one that does.
  func create(_ record: Record) async throws(RecordStoreFailure)
  /// The record by id, or nil only when absent. Unreadable bytes or a failed
  /// disk read throw a named failure; callers must not collapse it into absence.
  func read(_ id: DispatchID) async throws(RecordStoreFailure) -> Record?
  /// Records the ending of a running dispatch. Refuses a second ending, and an
  /// ending for a record that does not exist.
  func end(_ id: DispatchID, with ending: Ending) async throws(RecordStoreFailure)
  /// Discharges settlement after the chosen ending. Refuses a second completion.
  func complete(_ id: DispatchID, with completion: Completion) async throws(RecordStoreFailure)
  /// Persists owned-file cleanup before materializing a launch file.
  func plan(_ file: LaunchFile, for id: DispatchID) async throws(RecordStoreFailure)
  /// Retains a settlement fault across owner loss, as its word with its text
  /// beside it. Completion clears both.
  func fault(
    _ id: DispatchID,
    because word: String,
    detail: String?,
  ) async throws(RecordStoreFailure)
  func recordIsolatedHome(
    _ home: IsolatedHomeLease,
    for id: DispatchID,
  ) async throws(RecordStoreFailure)
  /// Sets the continuation handle once the worker has said what it is.
  func continueWith(_ continuation: String, for id: DispatchID) async throws(RecordStoreFailure)
  /// Opens the launch window: nobody yet knows what came of the spawn. Answers
  /// false when one was already authorised, because a second authorisation
  /// would be a second spawn nobody holds the identity of.
  func authoriseLaunch(for id: DispatchID) async throws(RecordStoreFailure) -> Bool
  /// Persists the spawned worker identity before the launch is handed to its caller.
  func recordProcess(
    _ pid: Int32,
    startedAt: ProcessStartTime?,
    for id: DispatchID,
  ) async throws(RecordStoreFailure)
  /// Atomically records identity and the absolute execution bound chosen at spawn.
  func recordProcess(
    _ pid: Int32,
    startedAt: ProcessStartTime?,
    launchDeadline: Date?,
    for id: DispatchID,
  ) async throws(RecordStoreFailure)
  /// Every record, oldest start first.
  func list() async throws(RecordStoreFailure) -> [Record]
  /// Per-record failures accompany readable records; root enumeration failures throw.
  func inventory() async throws(RecordStoreFailure) -> RecordInventory
  /// Removes a completed dispatch after acquiring its released custody claim.
  /// Running, ended-but-uncompleted and currently owned dispatches are refused.
  func remove(_ id: DispatchID) async throws(RecordStoreFailure)
}

public extension RecordStoring {
  /// A settlement fault with nothing to keep beside its word.
  func fault(_ id: DispatchID, because word: String) async throws(RecordStoreFailure) {
    try await fault(id, because: word, detail: nil)
  }

  func recordDirectory(for _: DispatchID) -> URL? {
    nil
  }

  func standingDirectory(for _: DispatchID) -> URL? {
    nil
  }

  func recordIsolatedHome(
    _ home: IsolatedHomeLease,
    for id: DispatchID,
  ) async throws(RecordStoreFailure) {
    throw .unwritable(id, "record store cannot persist an isolated home")
  }

  func recordProcess(
    _ pid: Int32,
    startedAt: ProcessStartTime?,
    launchDeadline: Date?,
    for id: DispatchID,
  ) async throws(RecordStoreFailure) {
    guard launchDeadline == nil else {
      throw .unwritable(id, "record store cannot persist a launch deadline")
    }
    try await recordProcess(pid, startedAt: startedAt, for: id)
  }

  var workspaceRoot: URL? {
    nil
  }

  /// A store that keeps no launch window admits the launch and records
  /// nothing; its records read queued until a spawn is registered.
  func authoriseLaunch(for _: DispatchID) async throws(RecordStoreFailure) -> Bool {
    true
  }

  func recordProcess(_ pid: Int32, for id: DispatchID) async throws(RecordStoreFailure) {
    try await recordProcess(pid, startedAt: nil, for: id)
  }

  func inventory() async throws(RecordStoreFailure) -> RecordInventory {
    try await RecordInventory(records: list())
  }

  /// The records a session started, oldest first.
  func list(session: String) async throws(RecordStoreFailure) -> [Record] {
    try await list().filter { $0.origin.session == session }
  }

  /// Unfinished custody and settlement, including records with an ending.
  func uncompleted() async throws(RecordStoreFailure) -> [Record] {
    try await list().filter { !$0.id.isLegacy && $0.completion == nil }
  }

  /// The records still running, oldest first.
  func running() async throws(RecordStoreFailure) -> [Record] {
    try await list().filter { $0.ending == nil }
  }
}

public extension RecordStoring {
  func candidates(
    after: RecordKey?,
    limit: Int,
  ) async throws(RecordStoreFailure) -> RecordCandidates {
    let view = try await inventory()
    let ordered = view.records.sorted { ($0.startedAt, $0.id.value) < ($1.startedAt, $1.id.value) }
      .filter { record in
        after.map { RecordKey(startedAt: record.startedAt, id: record.id) > $0 } ?? true
      }
    let selected = Array(ordered.prefix(limit))
    return RecordCandidates(
      records: selected,
      refusals: view.refusals,
      next: ordered.count > limit ? selected.last
        .map { RecordKey(startedAt: $0.startedAt, id: $0.id) } : nil,
    )
  }

  func cursorSecret() async throws(RecordStoreFailure) -> Data {
    MemoryLedgerSecret.value
  }
}
