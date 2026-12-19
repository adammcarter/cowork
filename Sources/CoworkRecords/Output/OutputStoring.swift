import CoworkContract
import Foundation

/// Where what a worker writes is kept. Beside its record; live while it runs,
/// sealed at the ending, swept when the sealed total passes its ceiling.
public protocol OutputStoring: Sendable {
  func readSource(_ source: OutputSource, of id: DispatchID) async throws(OutputStoreFailure)
    -> CapturedOutput
  /// Claims an empty output ledger before a worker can touch its directory.
  func create(_ id: DispatchID) async throws(OutputStoreFailure)
  /// Appends bytes to one stream of a running dispatch, trimming the oldest
  /// bytes when a live ceiling is passed. Refuses a sealed dispatch.
  func append(
    _ data: Data,
    to stream: WorkerStream,
    of id: DispatchID,
  ) async throws(OutputStoreFailure)
  /// What is kept of one stream. Empty for a dispatch that wrote nothing.
  func read(_ stream: WorkerStream, of id: DispatchID) async throws(OutputStoreFailure)
    -> CapturedOutput
  /// At most `maximumBytes` of one stream, starting `offset` bytes into what is
  /// kept now. Empty at or past the end, so a reader can walk a stream of any
  /// size from its start without ever holding it whole.
  func read(
    _ stream: WorkerStream,
    of id: DispatchID,
    from offset: Int,
    maximumBytes: Int,
  ) async throws(OutputStoreFailure) -> Data
  func recordRedactions(
    _ count: Int,
    for stream: WorkerStream,
    of id: DispatchID,
  ) async throws(OutputStoreFailure)
  /// States how one channel stopped. The first observation stands: a channel
  /// stops once, and a later word would overwrite what cowork actually saw.
  func recordEnding(
    _ ending: StreamEnding,
    for stream: WorkerStream,
    of id: DispatchID,
  ) async throws(OutputStoreFailure)
  /// Closes both streams for good. Refuses a second sealing.
  func seal(_ id: DispatchID) async throws(OutputStoreFailure)
  /// Reconciles finalization, including a seal persisted by an older owner.
  func finalize(_ id: DispatchID) async throws(OutputStoreFailure)
  /// Bytes of sealed output kept, across every dispatch.
  func sealedBytes() async throws(OutputStoreFailure) -> Int
  /// Startup retention may sweep only the records whose evidence is resolved.
  func sweepExpired(before: Date, eligible: Set<DispatchID>) async throws(OutputStoreFailure)
    -> [DispatchID]
  func sweepSealed(eligible: Set<DispatchID>) async throws(OutputStoreFailure) -> [DispatchID]
  /// Removes the oldest sealed outputs until the total is within the ceiling.
  /// Answers the dispatches whose output went. Running output is never swept.
  func sweepSealed() async throws(OutputStoreFailure) -> [DispatchID]
}

public extension OutputStoring {
  func readSource(
    _ source: OutputSource,
    of id: DispatchID,
  ) async throws(OutputStoreFailure) -> CapturedOutput {
    guard let stream = WorkerStream(rawValue: source.rawValue) else { throw .unreadable(
      id,
      "teardown output unavailable",
    ) }
    return try await read(stream, of: id)
  }

  func recordRedactions(
    _ count: Int,
    for stream: WorkerStream,
    of id: DispatchID,
  ) async throws(OutputStoreFailure) {}

  func recordEnding(
    _ ending: StreamEnding,
    for stream: WorkerStream,
    of id: DispatchID,
  ) async throws(OutputStoreFailure) {}

  func sweepExpired(before: Date, eligible: Set<DispatchID>) async throws(OutputStoreFailure)
    -> [DispatchID]
  {
    []
  }

  func sweepSealed(eligible: Set<DispatchID>) async throws(OutputStoreFailure) -> [DispatchID] {
    []
  }

  func finalize(_ id: DispatchID) async throws(OutputStoreFailure) {
    do { try await seal(id) } catch OutputStoreFailure.alreadySealed {}
  }

  func create(_ id: DispatchID) async throws(OutputStoreFailure) {
    try await append(Data(), to: .stdout, of: id)
  }
}
