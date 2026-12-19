import CoworkWorkers
import Foundation

/// A retained byte transport fake for negotiated worker protocols.
public actor MockProtocolWorker: ProcessHandle, ProcessInputWriting {
  public nonisolated let pid: Int32 = 123
  public nonisolated let events = AsyncStream<ProcessEvent> { $0.finish() }
  public private(set) var writes: [Data] = []
  public private(set) var closed = false

  public init() {}

  public func writeInput(_ bytes: Data) throws(InputFailure) {
    guard !closed else { throw .closed }
    writes.append(bytes)
  }

  public func closeInput() {
    closed = true
  }

  public func stop(gracePeriod _: Duration) {
    closed = true
  }
}
