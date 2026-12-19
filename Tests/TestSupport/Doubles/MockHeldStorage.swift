import CoworkContract
import CoworkRecords
import Foundation

/// A store with held operations and named disk faults, over the shared memory fakes.
public actor MockHeldStorage: RecordStoring, OutputStoring, Changing {
  public nonisolated let changes = Tally()
  public let records = MemoryRecordStore()
  public let output: MemoryOutputStore
  public private(set) var isHolding = false {
    didSet { changes.add("changed") }
  }

  public private(set) var endingCalls = 0 {
    didSet { changes.add("changed") }
  }

  public private(set) var sealCalls = 0 {
    didSet { changes.add("changed") }
  }

  private var held: CheckedContinuation<Void, Never>?
  private var holdNext: String?
  private var failedEnding = false
  private var failedEndings: Set<DispatchID> = []

  private var conversationFails = false

  public func failConversation(_ fails: Bool) {
    conversationFails = fails
  }

  public func converse(
    _ id: DispatchID, _ command: ConversationCommand,
  ) async throws(ConversationFailure) -> ConversationJournal {
    await pause("converse")
    if conversationFails {
      throw .storage(.unwritable(id, "journal refused"))
    }
    return try await records.converse(id, command)
  }

  public func failEnding(_ id: DispatchID) {
    failedEndings.insert(id)
  }

  private var failedCompletion = false
  private var failedFaultWrite = false

  public func failCompletion(_ fails: Bool) {
    failedCompletion = fails
  }

  public func failFaultWrite(_ fails: Bool) {
    failedFaultWrite = fails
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

  public func checkpoint(_ operation: String) async {
    await pause(operation)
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

  public func complete(
    _ id: DispatchID, with completion: Completion,
  ) async throws(RecordStoreFailure) {
    await pause("complete")
    if failedCompletion {
      throw .unwritable(id, "completion refused")
    }
    try await records.complete(id, with: completion)
  }

  public func plan(_ file: LaunchFile, for id: DispatchID) async throws(RecordStoreFailure) {
    await pause("launchFile")
    try await records.plan(file, for: id)
  }

  public func fault(
    _ id: DispatchID,
    because word: String,
    detail: String?,
  ) async throws(RecordStoreFailure) {
    if failedFaultWrite {
      throw .unwritable(id, "fault write refused")
    }
    try await records.fault(id, because: word, detail: detail)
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

  public func read(
    _ stream: WorkerStream,
    of id: DispatchID,
    from offset: Int,
    maximumBytes: Int,
  ) async -> Data {
    await output.read(stream, of: id, from: offset, maximumBytes: maximumBytes)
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
