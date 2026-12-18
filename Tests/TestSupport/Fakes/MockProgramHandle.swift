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
  public private(set) var stopped = false
  /// Every byte cowork has written to stdin, the launch's own included.
  public private(set) var written: Data
  /// "input" each time stdin moves, "event" each time one is said, "pulled"
  /// each time the reader asks for the next, "stopped" and "ended" once each.
  private let counts = Tally()
  private var queue: [ProcessEvent] = []
  private var said = 0
  private var pulls = 0
  private let containment: Containment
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
  ) {
    self.pid = pid
    self.spec = spec
    self.containment = containment
    taskBytes = spec.stdin?.count ?? 0
    written = spec.stdin ?? Data()
    unread = spec.stdin ?? Data()
    inputClosed = !spec.keepInputOpen
  }

  /// What the process says, in order, ending with how it ended. Whoever reads
  /// it asks for each next event only once it has finished with the last, which
  /// is what `whenTaken()` waits on.
  public nonisolated var events: AsyncStream<ProcessEvent> {
    AsyncStream { await self.nextEvent() }
  }

  /// Returns once the reader has finished with everything said so far and
  /// asked for more, or on cancellation: an event the program said before
  /// this has been fully handled by then, whatever it led to.
  public nonisolated func whenTaken() async {
    await counts.until("pulled") { await self.isDrained }
  }

  /// Returns once this process has been asked to stop, or on cancellation.
  public nonisolated func whenStopped() async {
    await counts.reach("stopped", 1)
  }

  /// True once this process has said its ending; false if the wait is
  /// cancelled first.
  @discardableResult
  public nonisolated func whenEnded() async -> Bool {
    await counts.reach("ended", 1)
    return counts.count("ended") > 0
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
    enqueue(.output(stream, bytes))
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

  /// Taken when the program read every byte of the launch's stdin task, as
  /// the real handle counts it at the pipe. A detached spec hands its task over
  /// as a file the real detached handle does not count, so it answers as that
  /// handle does.
  public func taskWasTaken() async -> Bool {
    guard spec.kernelStreams == nil else { return true }
    return consumed >= taskBytes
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
    enqueue(ending)
    ended = true
    counts.add("ended")
  }

  private var isDrained: Bool {
    pulls > said
  }

  private func enqueue(_ event: ProcessEvent) {
    queue.append(event)
    said += 1
    counts.add("event")
  }

  private func nextEvent() async -> ProcessEvent? {
    pulls += 1
    counts.add("pulled")
    while !Task.isCancelled {
      if !queue.isEmpty {
        return queue.removeFirst()
      }
      if ended {
        return nil
      }
      await counts.reach("event", counts.count("event") + 1)
    }
    return nil
  }
}
