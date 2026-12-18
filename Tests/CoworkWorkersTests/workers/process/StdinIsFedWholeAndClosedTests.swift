import CoworkRecords
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// How a run feeds a child's stdin, on the parts a running process feeds it
/// through, with the test reading where the child would. That a real child
/// receives its task is the end-to-end runner's to prove
/// (scripts/tests/e2e/run.py launch).
@Suite("workers.process.stdin-is-fed-whole-and-closed", .timeLimit(.minutes(1)))
struct StdinIsFedWholeAndClosedTests {
  // @use-case:workers.process.stdin-is-fed-whole-and-closed#unit-tests.stdin-suspends-on-a-full-pipe-and-closes-before-settlement
  @Test(arguments: [
    false,
    true,
  ])
  func `stdin suspends on a full pipe and closes before settlement`(stopped: Bool) async throws {
    let run = try PipedRun()
    defer { run.close() }
    // Nobody reads: the pipe fills long before eight MiB is in it.
    await run.start(stdin: Data(repeating: 120, count: 8 * 1024 * 1024))
    let writer = run.stdin.fileHandleForWriting.fileDescriptor
    #expect(fcntl(writer, F_GETFL) & O_NONBLOCK != 0, "stdin must never block an executor")

    // The child ends, closing its output; a descendant still holds stdin.
    if stopped {
      await run.drains.stopping()
      await run.input.close()
      try run.closeOutput()
      await run.drains.finish(with: .signalled(SIGTERM), group: 0)
    } else {
      try run.closeOutput()
      await run.drains.finish(with: .exited(0), group: 0)
    }
    await run.drains.settled()

    let stdin = run.takeStdin()
    #expect(
      stdin.closed,
      "settlement must close its stdin writer even while descendants hold the reader",
    )
    #expect(stdin.bytes.count < 8 * 1024 * 1024, "the writer waited on the full pipe")
  }

  // @use-case:end workers.process.stdin-is-fed-whole-and-closed#unit-tests.stdin-suspends-on-a-full-pipe-and-closes-before-settlement

  // @use-case:workers.process.stdin-is-fed-whole-and-closed#unit-tests.no-stdin-means-eof-at-once-a-program-that-reads-it-does-not-hang
  @Test func `no stdin means EOF at once; a program that reads it does not hang`() async throws {
    let run = try PipedRun()
    defer { run.close() }

    await run.start(stdin: nil)

    #expect(try await run.readStdinToEnd().isEmpty)
    #expect(await run.input.taskWasTaken())
  }

  // @use-case:end workers.process.stdin-is-fed-whole-and-closed#unit-tests.no-stdin-means-eof-at-once-a-program-that-reads-it-does-not-hang

  // @use-case:workers.process.stdin-is-fed-whole-and-closed#unit-tests.a-large-stdin-is-delivered-whole-even-to-a-slow-reader
  @Test func `a large stdin is delivered whole even to a slow reader`() async throws {
    let run = try PipedRun()
    defer { run.close() }
    let big = Data(repeating: UInt8(ascii: "x"), count: 1 << 20)

    await run.start(stdin: big)

    #expect(try await run.readStdinToEnd() == big)
    #expect(await run.input.taskWasTaken())
  }
  // @use-case:end workers.process.stdin-is-fed-whole-and-closed#unit-tests.a-large-stdin-is-delivered-whole-even-to-a-slow-reader
}
