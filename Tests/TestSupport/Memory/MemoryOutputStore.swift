import CoworkContract
import CoworkRecords
import Foundation

/// `OutputStoring` in memory, with the same ceilings and the same refusals as
/// the file store. It knows which dispatches exist through the record store it
/// is given, as the file store knows through the directories.
public actor MemoryOutputStore: KernelOutputStoring, Changing {
  public nonisolated let changes = Tally()
  private struct Kept {
    var bytes: [WorkerStream: Data] = [:]
    var dropped: [WorkerStream: Int] = [:]
    var sealedAt: Date?
    var sealedBytes = 0
    var endings: [WorkerStream: StreamEnding] = [:]
    var purged = false
    /// The worker wrote straight to the kept streams, so the seal transforms them.
    var kernelWritten = false
  }

  private let records: MemoryRecordStore
  private let ceilings: OutputCeilings
  private var kept: [DispatchID: Kept] = [:] {
    didSet { changes.add("changed") }
  }

  public init(records: MemoryRecordStore, ceilings: OutputCeilings = .none) {
    self.records = records
    self.ceilings = ceilings
  }

  public func append(
    _ data: Data,
    to stream: WorkerStream,
    of id: DispatchID,
  ) async throws(OutputStoreFailure) {
    guard await records.read(id) != nil else { throw .noSuchDispatch(id) }
    var entry = kept[id] ?? Kept()
    guard entry.sealedAt == nil else { throw .alreadySealed(id) }
    entry.bytes[stream, default: Data()].append(data)
    if let ceiling = ceilings.liveBytesPerSource {
      entry.dropped[stream, default: 0] += Self.trim(
        &entry.bytes[stream, default: Data()],
        to: ceiling,
      )
    }
    kept[id] = entry
    enforceLiveTotal()
  }

  public func readSource(
    _ source: OutputSource,
    of id: DispatchID,
  ) async throws(OutputStoreFailure) -> CapturedOutput {
    if source == .teardown {
      let chunks = await records.teardownOutput[id] ?? []
      return await CapturedOutput(
        bytes: chunks.reduce(Data(), +),
        droppedBytes: 0,
        sealed: records.read(id)?.completion != nil,
      )
    }
    return read(source == .stdout ? .stdout : .stderr, of: id)
  }

  public func read(_ stream: WorkerStream, of id: DispatchID) -> CapturedOutput {
    let entry = kept[id] ?? Kept()
    return CapturedOutput(
      bytes: entry.bytes[stream] ?? Data(),
      droppedBytes: entry.dropped[stream] ?? 0,
      sealed: entry.sealedAt != nil,
      ending: entry.endings[stream],
      purged: entry.purged,
      captured: kept[id] != nil,
    )
  }

  public func read(
    _ stream: WorkerStream,
    of id: DispatchID,
    from offset: Int,
    maximumBytes: Int,
  ) -> Data {
    let bytes = kept[id]?.bytes[stream] ?? Data()
    guard offset >= 0, maximumBytes > 0, offset < bytes.count else { return Data() }
    let start = bytes.startIndex + offset
    return Data(bytes[start ..< min(start + maximumBytes, bytes.endIndex)])
  }

  public func recordEnding(
    _ ending: StreamEnding,
    for stream: WorkerStream,
    of id: DispatchID,
  ) async throws(OutputStoreFailure) {
    guard await records.read(id) != nil else { throw .noSuchDispatch(id) }
    var entry = kept[id] ?? Kept()
    guard entry.sealedAt == nil else { throw .alreadySealed(id) }
    guard entry.endings[stream] == nil else { return }
    entry.endings[stream] = ending
    kept[id] = entry
  }

  public func seal(_ id: DispatchID) async throws(OutputStoreFailure) {
    guard await records.read(id) != nil else { throw .noSuchDispatch(id) }
    var entry = kept[id] ?? Kept()
    guard entry.sealedAt == nil else { throw .alreadySealed(id) }
    entry.sealedAt = Date()
    entry.sealedBytes = entry.bytes.values.reduce(0) { $0 + $1.count }
    kept[id] = entry
  }

  public func sealedBytes() -> Int {
    kept.values.filter { $0.sealedAt != nil }.reduce(0) { $0 + $1.sealedBytes }
  }

  public func sweepSealed() -> [DispatchID] {
    sweepSealed(eligible: Set(kept.keys))
  }

  public func sweepExpired(before: Date, eligible: Set<DispatchID>) -> [DispatchID] {
    let expired = kept.filter {
      eligible.contains($0.key) && ($0.value.sealedAt.map { $0 < before } ?? false)
        && $0.value.sealedBytes > 0
    }.sorted { ($0.value.sealedAt ?? .distantPast, $0.key.value)
      < ($1.value.sealedAt ?? .distantPast, $1.key.value)
    }
    for (id, _) in expired {
      purge(id)
    }
    return expired.map(\.key)
  }

  public func sweepSealed(eligible: Set<DispatchID>) -> [DispatchID] {
    guard let ceiling = ceilings.sealedBytesTotal else { return [] }
    var sealed = kept.filter { $0.value.sealedAt != nil && $0.value.sealedBytes > 0 }
      .sorted { ($0.value.sealedAt ?? .distantPast, $0.key.value) < (
        $1.value.sealedAt ?? .distantPast,
        $1.key.value,
      ) }
    var total = sealed.reduce(0) { $0 + $1.value.sealedBytes }
    sealed = sealed.filter { eligible.contains($0.key) }
    var removed: [DispatchID] = []
    while total > ceiling, !sealed.isEmpty {
      let (id, entry) = sealed.removeFirst()
      purge(id)
      total -= entry.sealedBytes
      removed.append(id)
    }
    return removed
  }

  /// Removes one sealed generation, as a sweep does: the bytes go, the record
  /// stays, and the answer becomes purged rather than empty.
  public func purge(_ id: DispatchID) {
    guard var entry = kept[id] else { return }
    entry.bytes = [:]
    entry.dropped = [:]
    entry.sealedBytes = 0
    entry.purged = true
    kept[id] = entry
  }

  private func enforceLiveTotal() {
    guard let ceiling = ceilings.liveBytesTotal else { return }
    while true {
      var total = 0
      var largest: (DispatchID, WorkerStream)?
      var largestSize = 0
      for (id, entry) in kept where entry.sealedAt == nil {
        for (stream, bytes) in entry.bytes {
          total += bytes.count
          if bytes.count > largestSize {
            largestSize = bytes.count
            largest = (id, stream)
          }
        }
      }
      guard total > ceiling, let (id, stream) = largest, var entry = kept[id] else { return }
      let keep = max(0, largestSize - (total - ceiling))
      entry.dropped[stream, default: 0] += Self.trim(
        &entry.bytes[stream, default: Data()],
        to: keep,
      )
      kept[id] = entry
    }
  }

  private static func trim(_ bytes: inout Data, to ceiling: Int) -> Int {
    guard bytes.count > ceiling else { return 0 }
    let dropped = bytes.count - ceiling
    bytes = Data(bytes.suffix(ceiling))
    return dropped
  }
}

public extension MemoryOutputStore {
  /// No descriptors to hand out in memory; the test appends what the kernel
  /// would have written. The dispatch is marked kernel-written, as the file
  /// store's ledger marks it, so the seal transforms it.
  func kernelStreams(_ id: DispatchID, input: Data) -> KernelStreams {
    kept[id, default: Kept()].kernelWritten = true
    return KernelStreams(input: .nullDevice, output: .nullDevice, errors: .nullDevice)
  }

  /// As the file store: a kernel-written dispatch's streams pass through the
  /// transform once, before the seal.
  func finalize(
    _ id: DispatchID,
    transforming: @Sendable () -> any OutputTransforming,
  ) async throws(OutputStoreFailure) {
    if var entry = kept[id], entry.kernelWritten, entry.sealedAt == nil {
      for stream in WorkerStream.allCases {
        var transform = transforming()
        var bytes = transform.consume(entry.bytes[stream] ?? Data())
        bytes.append(transform.finish())
        entry.bytes[stream] = bytes
      }
      kept[id] = entry
    }
    try await finalize(id)
  }
}
