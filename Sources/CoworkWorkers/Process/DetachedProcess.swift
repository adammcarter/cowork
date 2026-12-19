import CoworkRecords
import CoworkTransport
import Darwin
import Foundation

/// No output reader or writer belongs to this process handle. It keeps only
/// a copy of the task file, to see how far the child read it.
actor DetachedProcess: ProcessHandle {
  nonisolated let pid: Int32
  nonisolated let events: AsyncStream<ProcessEvent>
  private let observation: Task<Void, Never>
  private let stopping: GroupStop
  private let backlog: any InputBacklogMeasuring

  init(
    _ spec: ProcessSpec,
    streams: KernelStreams,
    signalling: any ProcessSignalling,
    clock: any Clock<Duration>,
  ) throws {
    backlog = try FileBacklog(streams.input)
    let pid = try DetachedSpawn().start(spec, streams: streams)
    self.pid = pid
    stopping = GroupStop(
      signalling: signalling,
      clock: clock,
      givesUpWhenCancelled: false,
    )
    let (events, continuation) = AsyncStream<ProcessEvent>.makeStream()
    self.events = events
    observation = Task { [clock] in
      // The shared kernel observer suspends until exit. WNOHANG then reaps
      // our child without blocking an executor, even after the session change.
      _ = await Readiness.shared.exit(of: pid, as: Waiter())
      var status: Int32 = 0
      while waitpid(pid, &status, WNOHANG) == 0 {
        try? await clock.sleep(for: GroupStop.poll)
      }
      let signal = status & 0x7F
      continuation.yield(signal == 0 ? .exited((status >> 8) & 0xFF) : .signalled(signal))
      continuation.finish()
    }
  }

  // @use-case:workers.process.what-the-child-left-unread-is-counted-when-it-ends#detached-task-judged-by-its-offset
  /// The task was taken when nothing of the file lies past the child's offset.
  /// When the offset cannot be read, all that is known is that the task was
  /// handed over whole, as a file.
  func taskWasTaken() async -> Bool {
    guard let unread = await backlog.release() else { return true }
    return unread == 0
  }

  // @use-case:end workers.process.what-the-child-left-unread-is-counted-when-it-ends#detached-task-judged-by-its-offset

  func stop(gracePeriod: Duration) async {
    await stopping.stop(group: pid, gracePeriod: gracePeriod)
    await observation.value
  }
}
