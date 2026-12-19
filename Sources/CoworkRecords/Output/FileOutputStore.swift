import CoworkContract
import CoworkFiles
import Foundation

/// Output as files beside the record: `stdout.log`, `stderr.log`, and
/// `output.json` for what the files cannot say — dropped counts and the seal.
///
/// An actor, so appends from several tasks take turns and a trim never races a
/// write. A live ceiling is kept by rewriting the file's tail; a ceiling is a
/// promise about disk, and a rewrite is the price of keeping it exactly.
public actor FileOutputStore: KernelOutputStoring {
  public let root: URL
  public let ceilings: OutputCeilings
  /// The time a seal or a purge is written at and a sweep judges seal times
  /// against: the wall clock, unless a test hands it a dial of its own.
  let now: @Sendable () -> Date
  private var owned: Set<DispatchID> = []

  public init(
    root: URL,
    ceilings: OutputCeilings = .none,
    now: @escaping @Sendable () -> Date = { Date() },
  ) {
    self.root = root
    self.ceilings = ceilings
    self.now = now
  }

  private func ledgerFile(_ id: DispatchID) -> URL {
    directory(id).appendingPathComponent("output.json")
  }

  public func create(_ id: DispatchID) async throws(OutputStoreFailure) {
    try requireNative(id)
    guard FileManager.default.fileExists(atPath: directory(id).path) else {
      throw .noSuchDispatch(id)
    }
    try admit(id)
    try createLedgerIfNeeded(id)
  }

  /// A dispatch is given its rings before its worker exists, or it is refused
  /// here. Spending the commitment after the launch would mean quietly
  /// shrinking capture a caller had already been promised.
  private func admit(_ id: DispatchID) throws(OutputStoreFailure) {
    guard let commitment = ceilings.liveBytesTotal,
          let perDispatch = ceilings.liveBytesPerDispatch,
          !owned.contains(id) else { return }
    var committed = perDispatch
    for other in owned {
      let ledger = try readLedger(other)
      guard ledger.sealedAt == nil, ledger.writer != .kernel else { continue }
      committed = try OutputLedger.add(committed, perDispatch, of: id)
    }
    guard committed <= commitment else {
      throw .retentionRefused(
        id,
        "retention: the live commitment of \(commitment) bytes is spent; "
          + "this dispatch needs \(perDispatch)",
      )
    }
  }

  // MARK: Appending

  public func append(
    _ data: Data,
    to stream: WorkerStream,
    of id: DispatchID,
  ) async throws(OutputStoreFailure) {
    try requireNative(id)
    guard FileManager.default.fileExists(atPath: directory(id).path)
    else { throw .noSuchDispatch(id) }
    try createLedgerIfNeeded(id)
    var ledger = try readLedger(id)
    guard ledger.sealedAt == nil else { throw .alreadySealed(id) }
    let target = file(stream, id)
    do {
      try OutputFile(url: target).append(data)
    } catch {
      throw .unwritable(id, "\(error)")
    }
    if ledger.writer != .kernel, let ceiling = ceilings.liveBytesPerSource {
      try ledger.drop(trim(target, to: ceiling, id), from: stream, of: id)
    }
    try writeLedger(ledger, id)
    try enforceLiveTotal()
  }

  /// Keeps the tail of a file within `ceiling` bytes; answers how many went.
  func trim(
    _ target: URL,
    to ceiling: Int,
    _ id: DispatchID,
  ) throws(OutputStoreFailure) -> Int {
    do {
      return try OutputFile(url: target).trim(to: ceiling)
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
      for id in owned.sorted(by: { $0.value < $1.value }) {
        let ledger = try readLedger(id)
        guard ledger.sealedAt == nil, ledger.writer != .kernel else { continue }
        for stream in WorkerStream.allCases {
          let size = size(file(stream, id))
          total = try OutputLedger.add(total, size, of: id)
          if size > (largest?.size ?? 0) {
            largest = LiveStream(id: id, stream: stream, size: size)
          }
        }
      }
      guard total > ceiling, let largest else { return }
      var ledger = try readLedger(largest.id)
      let keep = max(0, largest.size - (total - ceiling))
      try ledger.drop(
        trim(file(largest.stream, largest.id), to: keep, largest.id),
        from: largest.stream,
        of: largest.id,
      )
      try writeLedger(ledger, largest.id)
    }
  }

  /// One live stream and its size, for choosing which gives way.
  private struct LiveStream {
    let id: DispatchID
    let stream: WorkerStream
    let size: Int
  }

  public func readSource(
    _ source: OutputSource,
    of id: DispatchID,
  ) async throws(OutputStoreFailure) -> CapturedOutput {
    if source == .teardown {
      do {
        var bytes = Data()
        for name in ["teardown.stdout.log", "teardown.stderr.log"] {
          try bytes.append(TrustedRecordFile(
            url: directory(id).appending(path: name),
            inspecting: KernelFileStatus(),
          ).read(maximumBytes: 65536) ?? Data())
        }
        return try await CapturedOutput(
          bytes: bytes,
          droppedBytes: 0,
          sealed: FileRecordStore(root: root).read(id)?.completion != nil,
        )
      } catch { throw .unreadable(id, "teardown output read failed") }
    }
    return try await read(source == .stdout ? .stdout : .stderr, of: id)
  }

  public func recordRedactions(
    _ count: Int,
    for stream: WorkerStream,
    of id: DispatchID,
  ) async throws(OutputStoreFailure) {
    try createLedgerIfNeeded(id)
    var ledger = try readLedger(id)
    guard ledger.sealedAt == nil else { throw .alreadySealed(id) }
    guard count >= (ledger.redactions?[stream.rawValue] ?? 0),
          count <= OutputLedger.maximumCount
    else {
      throw .unwritable(id, "invalid redaction count")
    }
    if ledger.redactions == nil {
      ledger.redactions = [:]
    }
    ledger.redactions?[stream.rawValue] = count
    try writeLedger(ledger, id)
  }

  /// The first ending stands. A channel stops once; a second word would
  /// overwrite the observation cowork actually made.
  public func recordEnding(
    _ ending: StreamEnding,
    for stream: WorkerStream,
    of id: DispatchID,
  ) async throws(OutputStoreFailure) {
    try createLedgerIfNeeded(id)
    var ledger = try readLedger(id)
    guard ledger.sealedAt == nil else { throw .alreadySealed(id) }
    guard ledger.endings?[stream.rawValue] == nil else { return }
    if ledger.endings == nil {
      ledger.endings = [:]
    }
    ledger.endings?[stream.rawValue] = ending.rawValue
    try writeLedger(ledger, id)
  }

  // MARK: Reading

  public func read(
    _ stream: WorkerStream,
    of id: DispatchID,
  ) async throws(OutputStoreFailure) -> CapturedOutput {
    let ledger = try readLedger(id)
    let target = file(stream, id)
    let captured = FileManager.default.fileExists(atPath: ledgerFile(id).path)
      || FileManager.default.fileExists(atPath: target.path)
    guard FileManager.default.fileExists(atPath: target.path) else {
      return capture(Data(), ledger, stream, captured: captured)
    }
    do {
      return try capture(OutputFile(url: target).read(), ledger, stream, captured: captured)
    } catch {
      throw .unreadable(id, "\(error)")
    }
  }

  private func capture(
    _ bytes: Data,
    _ ledger: OutputLedger,
    _ stream: WorkerStream,
    captured: Bool,
  ) -> CapturedOutput {
    CapturedOutput(
      bytes: bytes,
      droppedBytes: ledger.dropped[stream.rawValue] ?? 0,
      sealed: ledger.sealedAt != nil,
      redactions: ledger.redactions?[stream.rawValue] ?? 0,
      generation: ledger.generation,
      flushed: ledger.flushed?[stream.rawValue] ?? false,
      ending: ledger.endings?[stream.rawValue].flatMap(StreamEnding.init(rawValue:)),
      purged: ledger.purgedAt != nil,
      captured: captured,
    )
  }

  // MARK: Sealing and sweeping

  public func seal(_ id: DispatchID) async throws(OutputStoreFailure) {
    try requireNative(id)
    guard FileManager.default.fileExists(atPath: directory(id).path)
    else { throw .noSuchDispatch(id) }
    var ledger = try readLedger(id)
    guard ledger.sealedAt == nil else { throw .alreadySealed(id) }
    if ledger.writer == .kernel {
      try retainKernelStreams(id, ledger: &ledger)
    }
    ledger.sealedAt = now()
    var bytes = 0
    for stream in WorkerStream.allCases {
      bytes = try OutputLedger.add(bytes, size(file(stream, id)), of: id)
    }
    ledger.sealedBytes = bytes
    ledger.generation = UUID().uuidString
    ledger.flushed = [:]
    for stream in WorkerStream.allCases {
      do {
        let target = file(stream, id)
        if !FileManager.default
          .fileExists(atPath: target.path)
        {
          try OutputFile(url: target).append(Data())
        }
        try OutputFile(url: target).synchronize()
        ledger.flushed?[stream.rawValue] = true
      } catch { throw .unwritable(id, "stream flush failed: \(error)") }
    }
    try finalizeStreams(id)
    // The durable seal certifies both streams were finalized. A partial
    // permissions failure remains retryable by a replacement store.
    try writeLedger(ledger, id)
  }

  public func finalize(_ id: DispatchID) async throws(OutputStoreFailure) {
    do { try await seal(id) } catch OutputStoreFailure.alreadySealed {
      try requireNative(id)
      // Before completion existed, the seal ledger could precede permissions.
      try finalizeStreams(id)
    }
  }

  private func finalizeStreams(_ id: DispatchID) throws(OutputStoreFailure) {
    for stream in WorkerStream.allCases
      where FileManager.default.fileExists(atPath: file(stream, id).path)
    {
      do { try OutputFile(url: file(stream, id)).permissions(0o400) } catch {
        throw .unwritable(id, "\(error)")
      }
    }
  }

  // MARK: The ledger and the disk

  func ids() throws(OutputStoreFailure) -> [DispatchID] {
    ((try? FileManager.default.contentsOfDirectory(atPath: dispatches.path)) ?? [])
      .compactMap(DispatchID.init).sorted { $0.value < $1.value }
  }

  func size(_ url: URL) -> Int {
    (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
  }

  func readLedger(_ id: DispatchID) throws(OutputStoreFailure) -> OutputLedger {
    let target = ledgerFile(id)
    guard FileManager.default.fileExists(atPath: target.path) else { return OutputLedger() }
    do {
      let decoder = JSONDecoder()
      decoder.dateDecodingStrategy = RecordDates.decoding
      let ledger = try decoder.decode(OutputLedger.self, from: Data(contentsOf: target))
      try ledger.validate(id)
      return ledger
    } catch {
      throw .unreadable(id, "\(error)")
    }
  }

  func writeLedger(
    _ ledger: OutputLedger,
    _ id: DispatchID,
  ) throws(OutputStoreFailure) {
    let target = ledgerFile(id)
    do {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      encoder.dateEncodingStrategy = RecordDates.encoding
      try AtomicRecordFile(url: target).write(
        encoder.encode(ledger),
        durable: ledger.sealedAt != nil,
      )
    } catch {
      throw .unwritable(id, "\(error)")
    }
  }

  /// Only the store that creates the ledger owns it for live-total trimming.
  /// Exclusive creation prevents two independent stores from both claiming it.
  private func createLedgerIfNeeded(_ id: DispatchID) throws(OutputStoreFailure) {
    try requireNative(id)
    let target = ledgerFile(id)
    guard !owned.contains(id) else { return }
    do {
      try AtomicRecordFile(url: target).write(
        JSONEncoder().encode(OutputLedger()),
        exclusively: true,
      )
      owned.insert(id)
    } catch CocoaError.fileWriteFileExists {
      throw .unreadable(id, "foreign output ledger")
    } catch { throw .unwritable(id, "\(error)") }
  }
}

extension FileOutputStore {
  private var dispatches: URL {
    root.appendingPathComponent("dispatches", isDirectory: true)
  }

  func directory(_ id: DispatchID) -> URL {
    dispatches.appendingPathComponent(id.value, isDirectory: true)
  }

  func file(_ stream: WorkerStream, _ id: DispatchID) -> URL {
    directory(id).appendingPathComponent("\(stream.rawValue).log")
  }

  func requireNative(_ id: DispatchID) throws(OutputStoreFailure) {
    do { try LegacyRecordRoot(root: root).requireNative(for: id) } catch { throw .unwritable(
      id,
      "\(error)",
    ) }
  }

  func sweepCandidates(eligible: Set<DispatchID>?) throws(OutputStoreFailure) -> [DispatchID] {
    guard let ceiling = ceilings.sealedBytesTotal else { return [] }
    let entries = try sealed().sorted(by: Sealed.before)
    var total = try total(entries)
    var removed: [DispatchID] = []
    for entry in entries where total > ceiling {
      guard eligible?.contains(entry.id) != false else { continue }
      if try prune(entry.id) {
        total -= entry.bytes
        removed.append(entry.id)
      }
    }
    return removed
  }

  func prune(_ id: DispatchID) throws(OutputStoreFailure) -> Bool {
    try requireNative(id)
    let held: any DispatchLockHolding
    do { held = try FileDispatchCustody(root: root).take(id) } catch RecordStoreFailure
      .custodyHeld { return false } catch
    { throw .unwritable(
      id,
      "\(error)",
    ) }
    defer { held.release() }
    var ledger = try readLedger(id)
    guard ledger.sealedAt != nil else { return false }
    for stream in WorkerStream.allCases {
      do {
        try FileManager.default.removeItem(at: file(stream, id))
      } catch CocoaError.fileNoSuchFile {
        continue
      } catch {
        throw .unwritable(id, "\(error)")
      }
    }
    ledger.sealedBytes = 0
    ledger.dropped = [:]
    ledger.purgedAt = now()
    ledger.purgeReason = OutputAccounting.generationDeleted
    try writeLedger(ledger, id)
    return true
  }
}

public extension FileOutputStore {
  func sweepExpired(before: Date, eligible: Set<DispatchID>) async throws(OutputStoreFailure)
    -> [DispatchID]
  {
    var removed: [DispatchID] = []
    // A time cowork cannot judge is not evidence that a transcript is old.
    for entry in try sealed().sorted(by: Sealed.before)
      where entry.trusted && entry.at < before && eligible.contains(entry.id)
    {
      if try prune(entry.id) {
        removed.append(entry.id)
      }
    }
    return removed
  }

  func sweepSealed(eligible: Set<DispatchID>) async throws(OutputStoreFailure) -> [DispatchID] {
    try sweepCandidates(eligible: eligible)
  }
}
