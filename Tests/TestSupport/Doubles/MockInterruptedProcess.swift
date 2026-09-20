import CoworkWorkers
import Darwin

/// The process remains real. A held signal path cannot finish on behalf of the
/// abandoned predecessor; only the successor has custody during the proof.
public struct MockInterruptedProcess: ProcessHandle {
  private let process: any ProcessHandle
  private let owner: MockInterruptedStorage
  private let duringStop: Bool

  public init(_ process: any ProcessHandle, owner: MockInterruptedStorage, duringStop: Bool) {
    self.process = process
    self.owner = owner
    self.duringStop = duringStop
  }

  public var pid: Int32 {
    process.pid
  }

  public var events: AsyncStream<ProcessEvent> {
    process.events
  }

  public func stop(gracePeriod: Duration) async {
    if duringStop {
      _ = kill(pid, SIGTERM)
      await owner.cut.checkpoint("duringStop")
    }
    guard await owner.alive else { return }
    await process.stop(gracePeriod: gracePeriod)
  }
}
