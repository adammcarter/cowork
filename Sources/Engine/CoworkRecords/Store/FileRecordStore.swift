import Foundation

/// Records as files: `<root>/dispatches/<id>/record.json`, owner-only.
///
/// Every write goes to a sibling temporary file and is renamed into place, so a
/// reader never sees half a record and a crash mid-write leaves the old one.
/// An actor, so two writers in one process take turns; two processes are kept
/// honest by the create-only open of the directory, which cannot succeed twice.
public actor FileRecordStore: RecordStoring {
  public let root: URL
  private let encoder: JSONEncoder
  private let decoder: JSONDecoder

  public init(root: URL) {
    self.root = root
    encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .iso8601
    decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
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
    do {
      try FileManager.default.createDirectory(
        at: dispatches, withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700],
      )
    } catch {
      throw .unwritable(nil, "\(error)")
    }
    // mkdir(2) is the lock: it succeeds for exactly one creator.
    guard mkdir(directory(record.id).path, 0o700) == 0 else {
      throw errno == EEXIST ? .alreadyExists(record.id) : .unwritable(
        record.id,
        String(cString: strerror(errno)),
      )
    }
    try write(record)
  }

  public func read(_ id: DispatchID) async throws(RecordStoreFailure) -> Record? {
    let path = file(id)
    guard FileManager.default.fileExists(atPath: path.path) else { return nil }
    do {
      return try decoder.decode(Record.self, from: Data(contentsOf: path))
    } catch {
      throw .unreadable(id, "\(error)")
    }
  }

  public func end(_ id: DispatchID, with ending: Ending) async throws(RecordStoreFailure) {
    guard var record = try await read(id) else { throw .notFound(id) }
    guard record.ending == nil else { throw .alreadyEnded(id) }
    record.ending = ending
    try write(record)
  }

  public func continueWith(
    _ continuation: String,
    for id: DispatchID,
  ) async throws(RecordStoreFailure) {
    guard var record = try await read(id) else { throw .notFound(id) }
    record.continuation = continuation
    try write(record)
  }

  public func list() async throws(RecordStoreFailure) -> [Record] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: dispatches.path)) ?? []
    var records: [Record] = []
    for name in names {
      // A directory that is not an id is not a record, whatever it holds.
      guard let id = DispatchID(name), let record = try await read(id) else { continue }
      records.append(record)
    }
    return records.sorted { ($0.startedAt, $0.id.value) < ($1.startedAt, $1.id.value) }
  }

  public func remove(_ id: DispatchID) async throws(RecordStoreFailure) {
    guard let record = try await read(id) else { throw .notFound(id) }
    guard record.ending != nil else { throw .stillRunning(id) }
    do {
      try FileManager.default.removeItem(at: directory(id))
    } catch {
      throw .unwritable(id, "\(error)")
    }
  }

  /// Temporary file beside the record, then rename: atomic on the same volume.
  private func write(_ record: Record) throws(RecordStoreFailure) {
    let target = file(record.id)
    let temporary = directory(record.id).appendingPathComponent(".record.json.\(getpid())")
    do {
      let data = try encoder.encode(record)
      try data.write(to: temporary, options: [.atomic])
      try FileManager.default.setAttributes(
        [.posixPermissions: 0o600],
        ofItemAtPath: temporary.path,
      )
      guard rename(temporary.path, target.path) == 0 else {
        throw RecordStoreFailure.unwritable(record.id, String(cString: strerror(errno)))
      }
    } catch let failure as RecordStoreFailure {
      throw failure
    } catch {
      throw .unwritable(record.id, "\(error)")
    }
  }
}
