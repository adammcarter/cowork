import Foundation

/// Output as files beside the record: `stdout.log`, `stderr.log`, and
/// `output.json` for what the files cannot say — dropped counts and the seal.
///
/// An actor, so appends from several tasks take turns and a trim never races a
/// write. A live ceiling is kept by rewriting the file's tail; a ceiling is a
/// promise about disk, and a rewrite is the price of keeping it exactly.
public actor FileOutputStore: OutputStoring {
  public let root: URL
  public let ceilings: OutputCeilings
  private var owned: Set<DispatchID> = []

  private struct Ledger: Codable, Equatable {
    var dropped: [String: Int] = [:]
    var sealedAt: Date?
    var sealedBytes: Int?
  }

  public init(root: URL, ceilings: OutputCeilings = .none) {
    self.root = root
    self.ceilings = ceilings
  }

  private var dispatches: URL {
    root.appendingPathComponent("dispatches", isDirectory: true)
  }

  private func directory(_ id: DispatchID) -> URL {
    dispatches.appendingPathComponent(id.value, isDirectory: true)
  }

  private func file(_ stream: WorkerStream, _ id: DispatchID) -> URL {
    directory(id).appendingPathComponent("\(stream.rawValue).log")
  }

  private func ledgerFile(_ id: DispatchID) -> URL {
    directory(id).appendingPathComponent("output.json")
  }

  // MARK: Appending

  public func append(
    _ data: Data,
    to stream: WorkerStream,
    of id: DispatchID,
  ) async throws(OutputStoreFailure) {
    guard FileManager.default.fileExists(atPath: directory(id).path)
    else { throw .noSuchDispatch(id) }
    try createLedgerIfNeeded(id)
    var ledger = try readLedger(id)
    guard ledger.sealedAt == nil else { throw .alreadySealed(id) }
    let target = file(stream, id)
    do {
      if !FileManager.default.fileExists(atPath: target.path) {
        try Data().write(to: target)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
      }
      let handle = try FileHandle(forWritingTo: target)
      defer { try? handle.close() }
      try handle.seekToEnd()
      try handle.write(contentsOf: data)
    } catch {
      throw .unwritable(id, "\(error)")
    }
    if let ceiling = ceilings.liveBytesPerSource {
      ledger.dropped[stream.rawValue, default: 0] += try trim(target, to: ceiling, id)
    }
    try writeLedger(ledger, id)
    try enforceLiveTotal()
  }

  /// Keeps the tail of a file within `ceiling` bytes; answers how many went.
  private func trim(
    _ target: URL,
    to ceiling: Int,
    _ id: DispatchID,
  ) throws(OutputStoreFailure) -> Int {
    do {
      let size = try FileManager.default.attributesOfItem(atPath: target.path)[.size] as? Int ?? 0
      guard size > ceiling else { return 0 }
      let bytes = try Data(contentsOf: target)
      let kept = bytes.suffix(ceiling)
      // `.atomic` writes an auxiliary file beside the target and renames it in,
      // so a reader never sees a half-trimmed stream.
      try Data(kept).write(to: target, options: [.atomic])
      try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
      return size - kept.count
    } catch {
      throw .unwritable(id, "\(error)")
    }
  }

  /// This store's running dispatches within the live total: the largest live
  /// stream gives way first, because it is the one crowding the others out.
  private func enforceLiveTotal() throws(OutputStoreFailure) {
    guard let ceiling = ceilings.liveBytesTotal else { return }
    while true {
      var largest: LiveStream?
      var total = 0
      for id in owned.sorted(by: { $0.value < $1.value }) where try readLedger(id).sealedAt == nil {
        for stream in WorkerStream.allCases {
          let size = self.size(file(stream, id))
          total += size
          if size > (largest?.size ?? 0) {
            largest = LiveStream(id: id, stream: stream, size: size)
          }
        }
      }
      guard total > ceiling, let largest else { return }
      var ledger = try readLedger(largest.id)
      let keep = max(0, largest.size - (total - ceiling))
      ledger.dropped[largest.stream.rawValue, default: 0] +=
      try trim(file(largest.stream, largest.id), to: keep, largest.id)
      try writeLedger(ledger, largest.id)
    }
  }

  /// One live stream and its size, for choosing which gives way.
  private struct LiveStream {
    let id: DispatchID
    let stream: WorkerStream
    let size: Int
  }

  // MARK: Reading

  public func read(
    _ stream: WorkerStream,
    of id: DispatchID,
  ) async throws(OutputStoreFailure) -> CapturedOutput {
    let ledger = try readLedger(id)
    let target = file(stream, id)
    guard FileManager.default.fileExists(atPath: target.path) else {
      return CapturedOutput(bytes: Data(), droppedBytes: 0, sealed: ledger.sealedAt != nil)
    }
    do {
      return try CapturedOutput(
        bytes: Data(contentsOf: target),
        droppedBytes: ledger.dropped[stream.rawValue] ?? 0,
        sealed: ledger.sealedAt != nil,
      )
    } catch {
      throw .unreadable(id, "\(error)")
    }
  }

  // MARK: Sealing and sweeping

  public func seal(_ id: DispatchID) async throws(OutputStoreFailure) {
    guard FileManager.default.fileExists(atPath: directory(id).path)
    else { throw .noSuchDispatch(id) }
    var ledger = try readLedger(id)
    guard ledger.sealedAt == nil else { throw .alreadySealed(id) }
    ledger.sealedAt = Date()
    ledger.sealedBytes = WorkerStream.allCases.reduce(0) { $0 + size(file($1, id)) }
    try writeLedger(ledger, id)
    for stream in WorkerStream.allCases
      where FileManager.default.fileExists(atPath: file(stream, id).path)
    {
      try? FileManager.default.setAttributes(
        [.posixPermissions: 0o400],
        ofItemAtPath: file(stream, id).path,
      )
    }
  }

  public func sealedBytes() async throws(OutputStoreFailure) -> Int {
    try sealed().reduce(0) { $0 + $1.bytes }
  }

  public func sweepSealed() async throws(OutputStoreFailure) -> [DispatchID] {
    guard let ceiling = ceilings.sealedBytesTotal else { return [] }
    var remaining = try sealed().sorted { ($0.at, $0.id.value) < ($1.at, $1.id.value) }
    var total = remaining.reduce(0) { $0 + $1.bytes }
    var removed: [DispatchID] = []
    while total > ceiling, !remaining.isEmpty {
      let oldest = remaining.removeFirst()
      for stream in WorkerStream.allCases {
        do {
          try FileManager.default.removeItem(at: file(stream, oldest.id))
        } catch CocoaError.fileNoSuchFile {
          continue
        } catch {
          throw .unwritable(oldest.id, "\(error)")
        }
      }
      var ledger = try readLedger(oldest.id)
      ledger.sealedBytes = 0
      ledger
        .dropped = Dictionary(uniqueKeysWithValues: WorkerStream.allCases.map { ($0.rawValue, -1) })
      try writeLedger(ledger, oldest.id)
      total -= oldest.bytes
      removed.append(oldest.id)
    }
    return removed
  }

  private struct Sealed {
    let id: DispatchID
    let at: Date
    let bytes: Int
  }

  private func sealed() throws(OutputStoreFailure) -> [Sealed] {
    var found: [Sealed] = []
    for id in try ids() {
      let ledger = try readLedger(id)
      if let at = ledger.sealedAt, let bytes = ledger.sealedBytes, bytes > 0 {
        found.append(Sealed(id: id, at: at, bytes: bytes))
      }
    }
    return found
  }

  // MARK: The ledger and the disk

  private func ids() throws(OutputStoreFailure) -> [DispatchID] {
    ((try? FileManager.default.contentsOfDirectory(atPath: dispatches.path)) ?? [])
      .compactMap(DispatchID.init).sorted { $0.value < $1.value }
  }

  private func size(_ url: URL) -> Int {
    (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
  }

  private func readLedger(_ id: DispatchID) throws(OutputStoreFailure) -> Ledger {
    let target = ledgerFile(id)
    guard FileManager.default.fileExists(atPath: target.path) else { return Ledger() }
    do {
      let decoder = JSONDecoder()
      decoder.dateDecodingStrategy = RecordDates.decoding
      return try decoder.decode(Ledger.self, from: Data(contentsOf: target))
    } catch {
      throw .unreadable(id, "\(error)")
    }
  }

  private func writeLedger(_ ledger: Ledger, _ id: DispatchID) throws(OutputStoreFailure) {
    let target = ledgerFile(id)
    do {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      encoder.dateEncodingStrategy = RecordDates.encoding
      try encoder.encode(ledger).write(to: target, options: [.atomic])
      try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
    } catch {
      throw .unwritable(id, "\(error)")
    }
  }

  /// Only the store that creates the ledger owns it for live-total trimming.
  /// Exclusive creation prevents two independent stores from both claiming it.
  private func createLedgerIfNeeded(_ id: DispatchID) throws(OutputStoreFailure) {
    let target = ledgerFile(id)
    guard !FileManager.default.fileExists(atPath: target.path) else { return }
    do {
      try JSONEncoder().encode(Ledger()).write(to: target, options: .withoutOverwriting)
      try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
      owned.insert(id)
    } catch CocoaError.fileWriteFileExists {
      return
    } catch { throw .unwritable(id, "\(error)") }
  }
}
