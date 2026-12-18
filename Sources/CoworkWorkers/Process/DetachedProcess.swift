import CoworkRecords
import CoworkTransport
import Darwin
import Foundation

/// No output reader or writer belongs to this process handle.
actor DetachedProcess: ProcessHandle {
  nonisolated let pid: Int32
  nonisolated let events: AsyncStream<ProcessEvent>
  nonisolated let writesItsOwnTranscript = true
  private let observation: Task<Void, Never>

  init(_ spec: ProcessSpec, streams: KernelStreams) throws {
    let pid = try DetachedSpawn().start(spec, streams: streams)
    self.pid = pid
    let (events, continuation) = AsyncStream<ProcessEvent>.makeStream()
    self.events = events
    observation = Task {
      // The shared kernel observer suspends until exit. WNOHANG then reaps
      // our child without blocking an executor, even after the session change.
      _ = await Readiness.shared.exit(of: pid, as: Waiter())
      var status: Int32 = 0
      while waitpid(pid, &status, WNOHANG) == 0 {
        try? await Task.sleep(for: .milliseconds(20))
      }
      let signal = status & 0x7F
      continuation.yield(signal == 0 ? .exited((status >> 8) & 0xFF) : .signalled(signal))
      continuation.finish()
    }
  }

  func stop(gracePeriod: Duration) async {
    _ = kill(-pid, SIGTERM)
    let deadline = ContinuousClock.now + gracePeriod
    while kill(-pid, 0) == 0, ContinuousClock.now < deadline {
      try? await Task.sleep(for: .milliseconds(20))
    }
    if kill(-pid, 0) == 0 {
      _ = kill(-pid, SIGKILL)
    }
    await observation.value
  }
}
