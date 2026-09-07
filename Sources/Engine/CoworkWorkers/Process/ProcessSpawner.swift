import CoworkRecords
import Foundation
import Synchronization

/// The one real spawner, over Foundation's Process.
///
/// Stdin is written on a task of its own, so a program that never reads it
/// cannot block the spawn. Each stream is read on its own handler into the
/// event stream, and the ending is sent once both streams have drained, so a
/// reader never sees an exit before the last bytes that preceded it.
public struct ProcessSpawner: ProcessSpawning {
  public init() {}

  public func spawn(_ spec: ProcessSpec) async throws(SpawnFailure) -> any ProcessHandle {
    guard FileManager.default.isExecutableFile(atPath: spec.executable) else {
      throw .noSuchExecutable(spec.executable)
    }
    if let directory = spec.workingDirectory {
      var isDirectory: ObjCBool = false
      guard FileManager.default.fileExists(atPath: directory, isDirectory: &isDirectory),
            isDirectory.boolValue
      else { throw .noSuchDirectory(directory) }
    }
    do {
      return try RunningProcess(spec)
    } catch {
      throw .failed("\(error)")
    }
  }
}

/// A process that has been started.
actor RunningProcess: ProcessHandle {
  nonisolated let pid: Int32
  nonisolated let events: AsyncStream<ProcessEvent>
  private let process: Process
  private let drains: Drains

  init(_ spec: ProcessSpec) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: spec.executable)
    process.arguments = spec.arguments
    process.environment = spec.environment
    if let directory = spec.workingDirectory {
      process.currentDirectoryURL = URL(fileURLWithPath: directory, isDirectory: true)
    }
    let stdout = Pipe()
    let stderr = Pipe()
    process.standardOutput = stdout
    process.standardError = stderr
    let stdin = Pipe()
    process.standardInput = stdin
    // A child that exits, or is stopped, while its stdin is still being
    // written turns the next write into SIGPIPE, whose default action kills
    // the writer: cowork itself. EPIPE on this descriptor instead, which the
    // writer already treats as the child having gone.
    _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

    let (events, continuation) = AsyncStream<ProcessEvent>.makeStream()
    let drains = Drains(continuation: continuation)
    stdout.fileHandleForReading.readabilityHandler = { handle in
      drains.read(handle, as: .stdout)
    }
    stderr.fileHandleForReading.readabilityHandler = { handle in
      drains.read(handle, as: .stderr)
    }
    process.terminationHandler = { process in
      let ending: ProcessEvent = process.terminationReason == .uncaughtSignal
        ? .signalled(process.terminationStatus) : .exited(process.terminationStatus)
      drains.finish(with: ending)
    }

    try process.run()
    self.process = process
    self.drains = drains
    pid = process.processIdentifier
    self.events = events

    // Feed stdin off the spawning task, then close it: EOF is what tells a
    // program that reads to the end that the task is complete.
    let input = spec.stdin
    Task.detached {
      if let input, !input.isEmpty {
        try? stdin.fileHandleForWriting.write(contentsOf: input)
      }
      try? stdin.fileHandleForWriting.close()
    }
  }

  func stop(gracePeriod: Duration) async {
    guard process.isRunning else { return }
    process.terminate()
    let deadline = ContinuousClock.now + gracePeriod
    while process.isRunning, ContinuousClock.now < deadline {
      try? await Task.sleep(for: .milliseconds(20))
    }
    if process.isRunning {
      kill(pid, SIGKILL)
    }
    // Wait for the ending to be recorded. A handle released while its pipes
    // are still draining is a readability handler running on freed state.
    await drains.settled()
  }
}

/// The two streams drain into one continuation, and the ending waits for both.
///
/// A `Mutex` rather than an actor because the calls into it are the pipes'
/// own readability handlers and the process's termination handler, which are
/// synchronous callbacks from Foundation and cannot suspend.
private final class Drains: Sendable {
  private struct State {
    var open: Set<WorkerStream> = [.stdout, .stderr]
    var ending: ProcessEvent?
    var finished = false
    var waiters: [CheckedContinuation<Void, Never>] = []
  }

  private let continuation: AsyncStream<ProcessEvent>.Continuation
  private let state = Mutex(State())

  init(continuation: AsyncStream<ProcessEvent>.Continuation) {
    self.continuation = continuation
  }

  func read(_ handle: FileHandle, as stream: WorkerStream) {
    let data = handle.availableData
    if data.isEmpty {
      handle.readabilityHandler = nil
      close(stream)
    } else {
      continuation.yield(.output(stream, data))
    }
  }

  func finish(with ending: ProcessEvent) {
    complete(state.withLock { state -> (ProcessEvent, [CheckedContinuation<Void, Never>])? in
      state.ending = ending
      return Self.settle(&state)
    })
  }

  /// Returns once the ending has been sent; at once if it already was.
  func settled() async {
    await withCheckedContinuation { waiter in
      let already = state.withLock { state -> Bool in
        if state.finished {
          return true
        }
        state.waiters.append(waiter)
        return false
      }
      if already {
        waiter.resume()
      }
    }
  }

  private func close(_ stream: WorkerStream) {
    complete(state.withLock { state -> (ProcessEvent, [CheckedContinuation<Void, Never>])? in
      state.open.remove(stream)
      return Self.settle(&state)
    })
  }

  /// Both streams closed and the ending known, exactly once: what to send, and
  /// who was waiting for it. Decided under the lock, delivered outside it.
  private static func settle(_ state: inout State) -> (ProcessEvent, [CheckedContinuation<
    Void,
    Never,
  >])? {
    guard state.open.isEmpty, let ending = state.ending, !state.finished else { return nil }
    state.finished = true
    let waiters = state.waiters
    state.waiters = []
    return (ending, waiters)
  }

  private func complete(_ decided: (ProcessEvent, [CheckedContinuation<Void, Never>])?) {
    guard let (ending, waiters) = decided else { return }
    continuation.yield(ending)
    continuation.finish()
    for waiter in waiters {
      waiter.resume()
    }
  }
}
