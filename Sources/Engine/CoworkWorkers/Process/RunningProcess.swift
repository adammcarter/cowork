import CoworkRecords
import Foundation
import Synchronization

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
    let drains = Drains(
      continuation: continuation,
      stdout: stdout.fileHandleForReading,
      stderr: stderr.fileHandleForReading,
    )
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
    // Foundation launches the child as its process-group leader. The group
    // survives that leader, so do not use process.isRunning as a guard here.
    _ = kill(-pid, SIGTERM)
    let deadline = ContinuousClock.now + gracePeriod
    while kill(-pid, 0) == 0, ContinuousClock.now < deadline {
      do { try await Task.sleep(for: .milliseconds(20)) } catch { break }
    }
    if kill(-pid, 0) == 0 {
      kill(-pid, SIGKILL)
    }
    // Wait for the ending to be recorded. A handle released while its pipes
    // are still draining is a readability handler running on freed state.
    await drains.settled()
  }
}
