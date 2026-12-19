import CoworkContract
import CoworkRecords
import Foundation

/// Records every read made of a memory output store, whole or ranged, so a
/// test can see how much of a stream a reader ever asked to hold at once.
public actor MockReadRecordingOutput: OutputStoring {
  /// The streams read whole, in order.
  public private(set) var wholeReads: [WorkerStream] = []
  /// The `maximumBytes` of every ranged read, in order.
  public private(set) var rangedReads: [Int] = []
  private let output: MemoryOutputStore

  public init(wrapping output: MemoryOutputStore) {
    self.output = output
  }

  public func append(
    _ data: Data,
    to stream: WorkerStream,
    of id: DispatchID,
  ) async throws(OutputStoreFailure) {
    try await output.append(data, to: stream, of: id)
  }

  public func read(_ stream: WorkerStream, of id: DispatchID) async -> CapturedOutput {
    wholeReads.append(stream)
    return await output.read(stream, of: id)
  }

  public func read(
    _ stream: WorkerStream,
    of id: DispatchID,
    from offset: Int,
    maximumBytes: Int,
  ) async -> Data {
    rangedReads.append(maximumBytes)
    return await output.read(stream, of: id, from: offset, maximumBytes: maximumBytes)
  }

  public func seal(_ id: DispatchID) async throws(OutputStoreFailure) {
    try await output.seal(id)
  }

  public func sealedBytes() async -> Int {
    await output.sealedBytes()
  }

  public func sweepSealed() async -> [DispatchID] {
    await output.sweepSealed()
  }
}
