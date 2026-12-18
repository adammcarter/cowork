import CoworkRecords
import CoworkWorkers
import Foundation

/// One process whose program is a Swift function rather than a file on disk.
///
/// The program reads its stdin a line at a time, says things on stdout and
/// stderr, and returns how it ended, so a test can stand a worker that speaks a
/// protocol behind the launcher without starting anything. Stopped, it is
/// cancelled and ends by signal at once. Real pipes, signals and exit codes are
/// proven against real processes by the journeys under scripts/tests, never
/// here.
public actor MockProgramHandle: ProcessHandle, ConversationInput, ProcessInputWriting {
  /// What the process runs: it is handed this handle and answers its ending.
  public typealias Program = @Sendable (MockProgramHandle) async -> ProcessEvent

  public nonisolated let pid: Int32
  /// What the launcher asked for: executable, arguments, environment, stdin.
  public nonisolated let spec: ProcessSpec
  public nonisolated let events: AsyncStream<ProcessEvent>
  public private(set) var stopped = false
  /// Every byte cowork has written to stdin, the launch's own included.
  public private(set) var written: Data
  private let saying: AsyncStream<ProcessEvent>.Continuation
  /// "input" each time stdin moves, "stopped" and "ended" once each.
  private let counts = Tally()
  private let containment: Containment
  private let pipeCapacity: Int
  private let taskBytes: Int
  private var unread: Data
  private var consumed = 0
  private var inputClosed: Bool
  private var ended = false
  private var running: Task<Void, Never>?

  init(
    pid: Int32,
    spec: ProcessSpec,
    containment: Containment,
    pipeCapacity: Int,
  ) {
    self.pid = pid
    self.spec = spec
    self.containment = containment
    self.pipeCapacity = pipeCapacity
    taskBytes = spec.stdin?.count ?? 0
    written = spec.stdin ?? Data()
    unread = spec.stdin ?? Data()
    inputClosed = !spec.keepInputOpen
    (events, saying) = AsyncStream.makeStream()
  }

  /// Returns once this process has been asked to stop, or on cancellation.
  public nonisolated func whenStopped() async {
    await counts.reach("stopped", 1)
  }

  /// Returns once this process has said its ending, or on cancellation.
  public nonisolated func whenEnded() async {
    await counts.reach("ended", 1)
  }

  /// The next line of stdin without its newline, or nil once stdin is closed
  /// and empty, or once the process is stopped. A last line with no newline is
  /// still a line.
  public func readLine() async -> Data? {
    while !Task.isCancelled, !stopped {
      if let newline = unread.firstIndex(of: 10) {
        let line = Data(unread[unread.startIndex ..< newline])
        take(line.count + 1)
        return line
      }
      if inputClosed {
        guard !unread.isEmpty else { return nil }
        let rest = unread
        take(rest.count)
        return rest
      }
      await counts.reach("input", counts.count("input") + 1)
    }
    return nil
  }

  /// Everything left on stdin once it is closed, exactly as written; what has
  /// arrived by then if the process is stopped first.
  public func readToEnd() async -> Data {
    while !Task.isCancelled, !stopped, !inputClosed {
      await counts.reach("input", counts.count("input") + 1)
    }
    let rest = unread
    take(rest.count)
    return rest
  }

  /// Writes `bytes` on `stream`, as the program printing them would.
  public func say(
    _ bytes: Data,
    on stream: WorkerStream = .stdout,
  ) {
    guard !ended else { return }
    saying.yield(.output(stream, bytes))
  }

  public func send(_ frame: ConversationFrame) async throws(InputFailure) {
    try writeInput(frame.bytes())
  }

  public func writeInput(_ bytes: Data) throws(InputFailure) {
    guard !inputClosed, !ended else { throw .closed }
    unread.append(bytes)
    written.append(bytes)
    counts.add("input")
  }

  public func closeInput() {
    inputClosed = true
    counts.add("input")
  }

  public func stop(gracePeriod _: Duration) async {
    stopped = true
    counts.add("stopped")
    counts.add("input")
    running?.cancel()
    end(with: .signalled(SIGTERM))
  }

  /// Taken when no more of the launch's stdin task is left unread than a pipe
  /// buffer of `pipeCapacity` bytes holds: the model of a pipe, not a pipe.
  public func taskWasTaken() async -> Bool {
    taskBytes - min(consumed, taskBytes) <= pipeCapacity
  }

  public func contained(for _: DispatchID) async -> Containment {
    containment
  }

  func run(_ program: @escaping Program) {
    running = Task {
      let ending = await program(self)
      end(with: ending)
    }
  }

  private func take(_ count: Int) {
    consumed += count
    unread = Data(unread.dropFirst(count))
  }

  private func end(with ending: ProcessEvent) {
    guard !ended else { return }
    ended = true
    saying.yield(ending)
    saying.finish()
    counts.add("ended")
  }
}
