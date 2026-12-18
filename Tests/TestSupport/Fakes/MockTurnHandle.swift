import CoworkRecords
import CoworkWorkers
import Foundation
import Synchronization

/// One turn's process that says nothing until the test lets it: then it says
/// its answer and exits. Stopped first, it ends by signal and says nothing.
public final class MockTurnHandle: ProcessHandle, Sendable {
  public let pid: Int32
  public let events: AsyncStream<ProcessEvent>
  private let continuation: AsyncStream<ProcessEvent>.Continuation
  private let answer: Data
  private let ended = Mutex(false)

  init(pid: Int32, answer: Data) {
    self.pid = pid
    self.answer = answer
    (events, continuation) = AsyncStream<ProcessEvent>.makeStream()
  }

  /// The turn's worker answers and exits.
  public func release() {
    end {
      $0.yield(.output(.stdout, answer))
      $0.yield(.exited(0))
    }
  }

  public func stop(gracePeriod _: Duration) async {
    end { $0.yield(.signalled(SIGTERM)) }
  }

  public func contained(for _: DispatchID) async -> Containment {
    .clean
  }

  private func end(_ saying: (AsyncStream<ProcessEvent>.Continuation) -> Void) {
    let first = ended.withLock { ended in
      defer { ended = true }
      return !ended
    }
    guard first else { return }
    saying(continuation)
    continuation.finish()
  }
}
