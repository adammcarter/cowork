import CoworkRecords
import CoworkWorkers
import Foundation

/// A detached worker: what it writes goes straight to the record, so its
/// handle says nothing but how it ended, when the test says it did.
public actor MockKernelHandle: ProcessHandle {
  public nonisolated let pid: Int32 = 4242
  public nonisolated let events: AsyncStream<ProcessEvent>
  public nonisolated let writesItsOwnTranscript = true
  private let continuation: AsyncStream<ProcessEvent>.Continuation

  public init() {
    (events, continuation) = AsyncStream.makeStream()
  }

  public func exit(_ status: Int32 = 0) {
    continuation.yield(.exited(status))
    continuation.finish()
  }

  public func stop(gracePeriod _: Duration) {
    continuation.yield(.signalled(15))
    continuation.finish()
  }
}
