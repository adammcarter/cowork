import CoworkContract
import CoworkFiles
import Foundation

/// Records as files: `<root>/dispatches/<id>/record.json`, owner-only.
///
/// Every write goes to a sibling temporary file and is renamed into place, so a
/// reader never sees half a record and a crash mid-write leaves the old one.
/// Every mutation takes a per-dispatch OS lock across its complete transaction.
public actor FileRecordStore: RecordStoring {
  public nonisolated var workspaceRoot: URL? {
    root.appending(path: "workspaces")
  }

  public let root: URL
  private let encoder: JSONEncoder
  private let decoder: JSONDecoder
  private let exclusion: any DispatchExcluding
  private let custody: any DispatchExcluding
  private let inspecting: any FileStatusReading

  public init(
    root: URL,
    inspecting: any FileStatusReading = KernelFileStatus(),
    clock: any Clock<Duration> = ContinuousClock(),
    lockWait: Duration = .seconds(5),
  ) {
    self.root = root
    custody = FileDispatchCustody(root: root)
    self.inspecting = inspecting
    exclusion = FileDispatchExclusion(root: root, clock: clock, wait: lockWait)
    encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = RecordDates.encoding
    decoder = JSONDecoder()
    decoder.dateDecodingStrategy = RecordDates.decoding
  }

  private var dispatches: URL {
    root.appendingPathComponent("dispatches", isDirectory: true)
  }

  private func directory(_ id: DispatchID) -> URL {
    dispatches.appendingPathComponent(id.value, isDirectory: true)
  }

  private func file(_ id: DispatchID) -> URL {
    directory(id).appendingPathComponent("record.json")
  }

  public func create(_ record: Record) async throws(RecordStoreFailure) {
    let held = try await exclusion.take(record.id)
    defer { held.release() }
    do {
      try FilePermissions.createDirectories(at: dispatches)
    } catch {
      throw .unwritable(nil, "\(error)")
    }
    // Creating the directory IS the lock: without `withIntermediateDirectories`
    // it succeeds for exactly one creator and throws `fileWriteFileExists` for
    // every other, which is mkdir(2)'s EEXIST with a type on it.
    do {
      try FilePermissions.createDirectory(at: directory(record.id))
    } catch CocoaError.fileWriteFileExists {
      throw .alreadyExists(record.id)
    } catch {
      throw .unwritable(record.id, "\(error)")
    }
    do {
      try AtomicRecordFile(url: directory(record.id).appending(path: "order.json")).write(
        encoder.encode(RecordKey(startedAt: record.startedAt, id: record.id)),
      )
    } catch { throw .unwritable(record.id, "ordering metadata: \(error)") }
    try write(record)
  }

  public func read(_ id: DispatchID) async throws(RecordStoreFailure) -> Record? {
    try snapshot(id)
  }

  private func snapshot(_ id: DispatchID) throws(RecordStoreFailure) -> Record? {
    // A v0 id names history this store does not read: no record of its own.
    if id.isLegacy {
      return nil
    }
    let path = file(id)
    do {
      guard let data = try TrustedRecordFile(url: path, inspecting: inspecting).read()
      else { return nil }
      return try decoder.decode(Record.self, from: data)
    } catch CocoaError.fileReadNoSuchFile {
      return nil
    } catch {
      throw .unreadable(id, "\(error)")
    }
  }

  public func converse(
    _ id: DispatchID, _ command: ConversationCommand,
  ) async throws(ConversationFailure) -> ConversationJournal {
    try command.validate()
    do {
      let held = try await exclusion.take(id)
      defer { held.release() }
      guard var record = try snapshot(id) else { throw ConversationFailure.unknown }
      let journal = try ConversationMutation.apply(command, to: &record)
      try write(record)
      return journal
    } catch let failure as ConversationFailure { throw failure
    } catch let failure as RecordStoreFailure { throw .storage(failure) } catch {
      throw .storage(.unwritable(
        id,
        "journal transaction failed",
      ))
    }
  }

  public func recordTeardown(
    _ id: DispatchID,
    stdout: Data,
    stderr: Data,
  ) async throws(RecordStoreFailure) {
    let held = try await exclusion.take(id)
    defer { held.release() }
    guard let record = try snapshot(id) else { throw .notFound(id) }
    guard record.completion == nil else { throw .alreadyCompleted(id) }
    guard stdout.count <= 65536, stderr.count <= 65536 else { throw .unwritable(
      id,
      "teardown output exceeds bound",
    ) }
    do {
      try AtomicRecordFile(url: directory(id).appending(path: "teardown.stdout.log")).write(stdout)
      try AtomicRecordFile(url: directory(id).appending(path: "teardown.stderr.log")).write(stderr)
    } catch { throw .unwritable(id, "teardown output write failed") }
  }

  public func end(_ id: DispatchID, with ending: Ending) async throws(RecordStoreFailure) {
    let held = try await exclusion.take(id)
    defer { held.release() }
    guard var record = try snapshot(id) else { throw .notFound(id) }
    guard record.ending == nil else { throw .alreadyEnded(id) }
    let proposed = record.declaredEnding(ending)
    guard record.state.mayBecome(proposed.state) else {
      throw .unwritable(
        id,
        "a \(record.state.rawValue) dispatch cannot end \(proposed.state.rawValue)",
      )
    }
    record.ending = proposed
    try write(record)
  }

  public func complete(
    _ id: DispatchID, with completion: Completion,
  ) async throws(RecordStoreFailure) {
    let held = try await exclusion.take(id)
    defer { held.release() }
    guard var record = try snapshot(id) else { throw .notFound(id) }
    guard record.ending != nil else { throw .stillRunning(id) }
    guard record.completion == nil else { throw .alreadyCompleted(id) }
    record.completion = completion
    record.settlementFault = nil
    record.settlementFaultDetail = nil
    try write(record)
  }

  public func plan(_ file: LaunchFile, for id: DispatchID) async throws(RecordStoreFailure) {
    let held = try await exclusion.take(id)
    defer { held.release() }
    guard var record = try snapshot(id) else { throw .notFound(id) }
    guard record.ending == nil else { throw .alreadyEnded(id) }
    record.launchFiles = (record.launchFiles ?? []) + [file]
    try write(record)
  }

  public func fault(
    _ id: DispatchID,
    because word: String,
    detail: String?,
  ) async throws(RecordStoreFailure) {
    let held = try await exclusion.take(id)
    defer { held.release() }
    guard var record = try snapshot(id) else { throw .notFound(id) }
    guard record.completion == nil else { throw .alreadyCompleted(id) }
    record.settlementFault = word
    record.settlementFaultDetail = detail
    try write(record)
  }

  public func recordIsolatedHome(_ home: IsolatedHomeLease, for id: DispatchID)
    async throws(RecordStoreFailure)
  {
    let held = try await exclusion.take(id)
    defer { held.release() }
    guard var record = try snapshot(id) else { throw .notFound(id) }
    guard record.ending == nil else { throw .alreadyEnded(id) }
    guard record.launchFacts != nil else { throw .unwritable(id, "launch facts unavailable") }
    record.launchFacts?.isolatedHome = home
    try write(record)
  }

  public func continueWith(
    _ continuation: String,
    for id: DispatchID,
  ) async throws(RecordStoreFailure) {
    let held = try await exclusion.take(id)
    defer { held.release() }
    guard var record = try snapshot(id) else { throw .notFound(id) }
    record.continuation = continuation
    try write(record)
  }

  public func authoriseLaunch(for id: DispatchID) async throws(RecordStoreFailure) -> Bool {
    let held = try await exclusion.take(id)
    defer { held.release() }
    guard var record = try snapshot(id) else { throw .notFound(id) }
    guard record.ending == nil else { throw .alreadyEnded(id) }
    guard record.launchAuthorisedAt == nil, record.pid == nil else { return false }
    record.launchAuthorisedAt = Date()
    try write(record)
    return true
  }

  public func recordProcess(
    _ pid: Int32,
    startedAt: ProcessStartTime?,
    for id: DispatchID,
  ) async throws(RecordStoreFailure) {
    try await recordProcess(pid, startedAt: startedAt, launchDeadline: nil, for: id)
  }

  public func recordProcess(
    _ pid: Int32,
    startedAt: ProcessStartTime?,
    launchDeadline: Date?,
    for id: DispatchID,
  ) async throws(RecordStoreFailure) {
    let held = try await exclusion.take(id)
    defer { held.release() }
    guard var record = try snapshot(id) else { throw .notFound(id) }
    guard record.ending == nil else { throw .alreadyEnded(id) }
    record.pid = pid
    record.processStartTime = startedAt
    record.launchDeadline = record.launchDeadline ?? launchDeadline
    try write(record)
  }

  public func list() async throws(RecordStoreFailure) -> [Record] {
    try await inventory().records
  }

  public func inventory() async throws(RecordStoreFailure) -> RecordInventory {
    let names: [String]
    do {
      names = try FileManager.default.contentsOfDirectory(atPath: dispatches.path).sorted()
    } catch CocoaError.fileReadNoSuchFile {
      return RecordInventory(records: [])
    } catch { throw .unreadable(nil, "could not enumerate records: \(error)") }
    var records: [Record] = []
    var refusals: [RecordStoreFailure] = []
    for name in names {
      // A directory that is not an id is not a record, whatever it holds.
      guard let id = DispatchID(name) else { continue }
      do {
        if let record = try snapshot(id) {
          records.append(record)
        }
      } catch { refusals.append(error) }
    }
    return RecordInventory(
      records: records.sorted { ($0.startedAt, $0.id.value) < ($1.startedAt, $1.id.value) },
      refusals: refusals,
    )
  }

  public func remove(_ id: DispatchID) async throws(RecordStoreFailure) {
    let claim = try await custody.take(id)
    defer { claim.release() }
    let held = try await exclusion.take(id)
    defer { held.release() }
    guard let record = try snapshot(id) else { throw .notFound(id) }
    guard record.ending != nil else { throw .stillRunning(id) }
    guard record.completion != nil else { throw .uncompleted(id) }
    do {
      try FileManager.default.removeItem(at: directory(id))
    } catch {
      throw .unwritable(id, "\(error)")
    }
  }

  /// Publish a complete, already-private inode through the held directory.
  private func write(_ record: Record) throws(RecordStoreFailure) {
    let target = file(record.id)
    do {
      try AtomicRecordFile(url: target).write(encoder.encode(record))
    } catch {
      throw .unwritable(record.id, "\(error)")
    }
  }
}
