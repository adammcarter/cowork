import Foundation

/// Records as files: `<root>/dispatches/<id>/record.json`, owner-only.
///
/// Every write goes to a sibling temporary file and is renamed into place, so a
/// reader never sees half a record and a crash mid-write leaves the old one.
/// Every mutation takes a per-dispatch OS lock across its complete transaction.
public actor FileRecordStore: RecordStoring {
  public let root: URL
  private let encoder: JSONEncoder
  private let decoder: JSONDecoder
  private let exclusion: any DispatchExcluding
  private let custody: any DispatchExcluding

  public init(root: URL) {
    self.root = root
    exclusion = FileDispatchExclusion(root: root)
    custody = FileDispatchCustody(root: root)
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
      try FileManager.default.createDirectory(
        at: dispatches,
        withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700],
      )
    } catch {
      throw .unwritable(nil, "\(error)")
    }
    // Creating the directory IS the lock: without `withIntermediateDirectories`
    // it succeeds for exactly one creator and throws `fileWriteFileExists` for
    // every other, which is mkdir(2)'s EEXIST with a type on it.
    do {
      try FileManager.default.createDirectory(
        at: directory(record.id),
        withIntermediateDirectories: false,
        attributes: [.posixPermissions: 0o700],
      )
    } catch CocoaError.fileWriteFileExists {
      throw .alreadyExists(record.id)
    } catch {
      throw .unwritable(record.id, "\(error)")
    }
    try write(record)
  }

  public func read(_ id: DispatchID) async throws(RecordStoreFailure) -> Record? {
    try snapshot(id)
  }

  private func snapshot(_ id: DispatchID) throws(RecordStoreFailure) -> Record? {
    let path = file(id)
    do {
      return try decoder.decode(Record.self, from: Data(contentsOf: path))
    } catch CocoaError.fileReadNoSuchFile {
      return nil
    } catch {
      throw .unreadable(id, "\(error)")
    }
  }

  public func end(_ id: DispatchID, with ending: Ending) async throws(RecordStoreFailure) {
    let held = try await exclusion.take(id)
    defer { held.release() }
    guard var record = try snapshot(id) else { throw .notFound(id) }
    guard record.ending == nil else { throw .alreadyEnded(id) }
    record.ending = ending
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

  public func fault(_ id: DispatchID, because message: String) async throws(RecordStoreFailure) {
    let held = try await exclusion.take(id)
    defer { held.release() }
    guard var record = try snapshot(id) else { throw .notFound(id) }
    guard record.completion == nil else { throw .alreadyCompleted(id) }
    record.settlementFault = message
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

  public func recordProcess(
    _ pid: Int32,
    startedAt: ProcessStartTime?,
    for id: DispatchID,
  ) async throws(RecordStoreFailure) {
    let held = try await exclusion.take(id)
    defer { held.release() }
    guard var record = try snapshot(id) else { throw .notFound(id) }
    guard record.ending == nil else { throw .alreadyEnded(id) }
    record.pid = pid
    record.processStartTime = startedAt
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

  /// `.atomic` IS the temp-file-then-rename: Foundation writes an auxiliary
  /// file beside the target and renames it into place, so a reader sees the old
  /// record or the new one and never half of either. The mode is set after the
  /// rename; the enclosing directory is 0700, so no other party can reach the
  /// file in the moment between.
  private func write(_ record: Record) throws(RecordStoreFailure) {
    let target = file(record.id)
    do {
      try encoder.encode(record).write(to: target, options: [.atomic])
      try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
    } catch {
      throw .unwritable(record.id, "\(error)")
    }
  }
}
