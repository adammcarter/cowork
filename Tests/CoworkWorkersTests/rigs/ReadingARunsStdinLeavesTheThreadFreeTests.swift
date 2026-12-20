import Foundation
import Testing
import TestSupport

/// PipedRun reads stdin as a child would, while the run's own delivery is what
/// puts the bytes there. A read that blocked its thread instead of suspending
/// held a cooperative thread until bytes came; on a three-thread runner, three
/// of them at once left no thread for anything, and every test stopped.
@Suite("reading a run's stdin leaves the thread free", .timeLimit(.minutes(1)))
struct ReadingARunsStdinLeavesTheThreadFreeTests {
  @Test func `a read that finds nothing yet gives its thread back`() async throws {
    let run = try PipedRun()
    defer { run.close() }
    let executor = ManualTaskExecutor()
    let read = Task(executorPreference: executor) {
      try await run.readStdin(count: 4)
    }

    // The read runs on this thread, finds nothing, and must suspend and hand
    // the thread back. A read that blocked there would never come back, and
    // nothing below would run.
    executor.runUntilIdle()

    await run.start(stdin: Data("task".utf8))
    let serving = Task { await executor.serve() }
    let got = try await read.value
    serving.cancel()
    #expect(got == Data("task".utf8))
  }
}
