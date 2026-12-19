import CoworkContract
import CoworkRecords
import Darwin
import Foundation

/// Owns both reader tasks and the post-exit deadline. Closing stops reads first,
/// preserves pending chunks, joins readers and stdin, then publishes the ending.
actor Drains {
  private let output: ProcessOutputQueue
  private let readers: [WorkerStream: ProcessPipeReader]
  private let input: StdinDelivery
  private var open: Set<WorkerStream> = [
    .stdout,
    .stderr,
  ]
  private var ending: ProcessEvent?
  private var group: Int32?
  private var isStopping = false
  private var timer: Task<Void, Never>?
  private var completion: Task<Void, Never>?
  private var completed = false
  private var waiters: [CheckedContinuation<Void, Never>] = []
  private let clock: any Clock<Duration>
  private let signalling: any ProcessSignalling
  private let onReaderEnded: @Sendable (WorkerStream) -> Void

  /// The clock runs the post-exit drain allowance; the signalling kills a
  /// group the leader left behind. Both default to the real ones. A reader
  /// that ends tells `onReaderEnded`, which by default is nobody.
  init(
    output: ProcessOutputQueue,
    stdout: FileHandle,
    stderr: FileHandle,
    input: StdinDelivery,
    clock: any Clock<Duration> = ContinuousClock(),
    signalling: any ProcessSignalling = SystemProcessSignals(),
    onReaderEnded: @escaping @Sendable (WorkerStream) -> Void = { _ in },
  ) throws {
    self.onReaderEnded = onReaderEnded
    self.output = output
    self.input = input
    self.clock = clock
    self.signalling = signalling
    readers = try [
      .stdout: ProcessPipeReader(stdout),
      .stderr: ProcessPipeReader(stderr),
    ]
  }

  func start() async {
    for (stream, reader) in readers {
      await reader.start(into: output, as: stream) { await self.readerFinished(stream) }
    }
  }

  func stopping() {
    isStopping = true
  }

  /// How each channel stopped, as its reader saw it. A channel still open has
  /// no ending yet and contributes none.
  func endings() async -> [WorkerStream: StreamEnding] {
    var found: [WorkerStream: StreamEnding] = [:]
    for (stream, reader) in readers {
      found[stream] = await reader.howItEnded()
    }
    return found
  }

  func finish(with ending: ProcessEvent, group: Int32) {
    guard self.ending == nil else { return }
    self.ending = ending
    self.group = group
    if open.isEmpty {
      complete()
    } else {
      timer = Task { [clock] in
        do { try await clock.sleep(for: .milliseconds(250)) } catch { return }
        complete()
      }
    }
  }

  func abort() async {
    ending = .exited(127)
    complete()
    await completion?.value
  }

  func settled() async {
    if let completion {
      await completion.value
    } else if !completed {
      await withCheckedContinuation { waiters.append($0) }
    }
  }

  private func readerFinished(_ stream: WorkerStream) {
    open.remove(stream)
    onReaderEnded(stream)
    if open.isEmpty, ending != nil {
      complete()
    }
  }

  private func complete() {
    guard completion == nil, let ending else { return }
    completion = Task {
      timer?.cancel()
      await timer?.value
      var final: [WorkerStream: Data] = [:]
      for (stream, reader) in readers {
        final[stream] = await reader.finishReading()
      }
      await output.drainPending()
      for reader in readers.values {
        await reader.joined()
      }
      // A send may still have been waiting to enter the queue actor when we
      // stopped its reader. Join it before appending this pipe's final bytes.
      for (stream, bytes) in final {
        _ = await output.send(bytes, from: stream)
      }
      await input.release()
      if !isStopping, let group, group > 1, signalling.send(0, to: -group) {
        signalling.send(SIGKILL, to: -group)
      }
      await output.finish(with: ending)
      completed = true
      let waiting = waiters
      waiters = []
      for waiter in waiting {
        waiter.resume()
      }
    }
  }
}
