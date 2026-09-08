import CoworkRecords
import Foundation

/// A store with held operations and named disk faults, over the shared memory fakes.
public actor HeldStorage: RecordStoring, OutputStoring {
  public let records = MemoryRecordStore()
  public let output: MemoryOutputStore
  public private(set) var isHolding = false
  public private(set) var endingCalls = 0
  public private(set) var sealCalls = 0
  private var held: CheckedContinuation<Void, Never>?
  private var holdNext: String?
  private var failedEnding = false
  private var failedEndings: Set<DispatchID> = []

  public func failEnding(_ id: DispatchID) {
    failedEndings.insert(id)
  }

  private var failedSeal = false
  private var failedAppend: OutputStoreFailure?

  public init() {
    output = MemoryOutputStore(records: records)
  }

  public func hold(_ operation: String) {
    holdNext = operation
  }

  public func fail(ending: Bool = false, seal: Bool = false, append: OutputStoreFailure? = nil) {
    failedEnding = ending
    failedSeal = seal
    failedAppend = append
  }

  public func release() {
    held?.resume()
    held = nil
    isHolding = false
  }

  private func pause(_ operation: String) async {
    guard holdNext == operation else { return }
    holdNext = nil
    isHolding = true
    await withCheckedContinuation { held = $0 }
  }

  public func create(_ record: Record) async throws(RecordStoreFailure) {
    try await records.create(record)
  }

  public func read(_ id: DispatchID) async -> Record? {
    let snapshot = await records.read(id)
    await pause("read")
    return snapshot
  }

  public func end(_ id: DispatchID, with ending: Ending) async throws(RecordStoreFailure) {
    endingCalls += 1
    await pause("end")
    if failedEnding || failedEndings.contains(id) {
      throw .unwritable(id, "disk full")
    }
    try await records.end(id, with: ending)
  }

  public func recordProcess(
    _ pid: Int32,
    startedAt: ProcessStartTime?,
    for id: DispatchID,
  ) async throws(RecordStoreFailure) {
    try await records.recordProcess(pid, startedAt: startedAt, for: id)
  }

  public func continueWith(
    _ continuation: String,
    for id: DispatchID,
  ) async throws(RecordStoreFailure) {
    try await records.continueWith(continuation, for: id)
  }

  public func list() async -> [Record] {
    await records.list()
  }

  public func remove(_ id: DispatchID) async throws(RecordStoreFailure) {
    try await records.remove(id)
  }

  public func append(
    _ bytes: Data,
    to stream: WorkerStream,
    of id: DispatchID,
  ) async throws(OutputStoreFailure) {
    await pause("append")
    if let failedAppend {
      throw failedAppend
    }
    try await output.append(bytes, to: stream, of: id)
  }

  public func read(_ stream: WorkerStream, of id: DispatchID) async -> CapturedOutput {
    await output.read(stream, of: id)
  }

  public func seal(_ id: DispatchID) async throws(OutputStoreFailure) {
    sealCalls += 1
    await pause("seal")
    if failedSeal {
      throw .unwritable(id, "seal refused")
    }
    try await output.seal(id)
  }

  public func sealedBytes() async -> Int {
    await output.sealedBytes()
  }

  public func sweepSealed() async -> [DispatchID] {
    await output.sweepSealed()
  }
}
