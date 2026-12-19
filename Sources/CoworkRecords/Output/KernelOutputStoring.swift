import CoworkContract
import Foundation

/// A store that can hand private stream descriptors directly to a worker.
public protocol KernelOutputStoring: OutputStoring {
  func kernelStreams(_ id: DispatchID, input: Data) async throws(OutputStoreFailure)
    -> KernelStreams
  /// Called only after process observation; transforms precede retention and seal.
  func finalize(
    _ id: DispatchID,
    transforming: @Sendable () -> any OutputTransforming,
  ) async throws(OutputStoreFailure)
}

public extension KernelOutputStoring {
  func finalize(
    _ id: DispatchID,
    transforming: @Sendable () -> any OutputTransforming,
  ) async throws(OutputStoreFailure) {
    try await finalize(id)
  }
}
