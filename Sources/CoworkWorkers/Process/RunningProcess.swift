import CoworkRecords
import Foundation

/// A process that has been started.
actor RunningProcess: ProcessHandle, ConversationInput, ProcessInputWriting {
  nonisolated let pid: Int32
  nonisolated let events: AsyncStream<ProcessEvent>
  private let process: Process
  private let drains: Drains
  private let input: StdinDelivery
  private let surveying: any ContainmentSurveying
  /// Read the moment the leader exists, because after it is reaped nothing can
  /// tell its number apart from the next process to be given it.
  private let born: ProcessStartTime?
  private let stopping: GroupStop

  init(
    _ spec: ProcessSpec,
    surveying: any ContainmentSurveying,
    identifying: any ProcessIdentifying,
    signalling: any ProcessSignalling,
    clock: any Clock<Duration>,
  ) async throws {
    self.surveying = surveying
    stopping = GroupStop(
      signalling: signalling,
      clock: clock,
      givesUpWhenCancelled: true,
    )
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
    let writer = try StdinWriter(stdin.fileHandleForWriting)
    let input = StdinDelivery(writer: writer)
    self.input = input
    let output = ProcessOutputQueue()
    let drains = try Drains(
      output: output,
      stdout: stdout.fileHandleForReading,
      stderr: stderr.fileHandleForReading,
      input: input,
      clock: clock,
      signalling: signalling,
    )
    let events = AsyncStream(unfolding: { await output.next() })
    await drains.start()
    await input.start(spec.stdin, keepOpen: spec.keepInputOpen)
    process.terminationHandler = { process in
      let ending: ProcessEvent = process.terminationReason == .uncaughtSignal
        ? .signalled(process.terminationStatus) : .exited(process.terminationStatus)
      Task { await drains.finish(with: ending, group: process.processIdentifier) }
    }

    do {
      try process.run()
    } catch {
      await drains.abort()
      throw error
    }

    self.process = process
    self.drains = drains
    pid = process.processIdentifier
    born = await identifying.startTime(of: process.processIdentifier)
    self.events = events
  }

  func send(_ frame: ConversationFrame) async throws(InputFailure) {
    try await input.send(frame)
  }

  func writeInput(_ bytes: Data) async throws(InputFailure) {
    try await input.write(bytes)
  }

  func closeInput() async {
    await input.close()
  }

  func taskWasTaken() async -> Bool {
    await input.taskWasTaken()
  }

  func streamEndings() async -> [WorkerStream: StreamEnding] {
    await drains.endings()
  }

  func stop(gracePeriod: Duration) async {
    await drains.stopping()
    await input.close()
    // Foundation launches the child as its process-group leader. The group
    // survives that leader, so do not use process.isRunning as a guard here.
    await stopping.stop(group: pid, gracePeriod: gracePeriod)
    // Reader and stdin tasks must have left their descriptors before returning.
    await drains.settled()
  }

  /// Foundation launches the child as its own process-group leader, so the pid
  /// IS the group. The survey runs here rather than in the run because only a
  /// handle that really started a group has one to search.
  func contained(for id: DispatchID) async -> Containment {
    guard pid > 1 else { return await surveying.survey(id, group: nil) }
    return await surveying.survey(id, group: ProcessGroup(leader: pid, started: born))
  }
}
