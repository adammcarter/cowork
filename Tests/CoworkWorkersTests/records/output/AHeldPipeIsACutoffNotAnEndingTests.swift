import CoworkRecords
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The first two run on the parts a running process reads its child through,
/// wired to in-process pipes: the test says what the child would, and holds a
/// pipe open where the child's helper would.
@Suite("records.output.a-held-pipe-is-a-cutoff-not-an-ending", .timeLimit(.minutes(1)))
struct AHeldPipeIsACutoffNotAnEndingTests {
  // @use-case:records.output.a-held-pipe-is-a-cutoff-not-an-ending#unit-tests.a-helper-holding-stdout-makes-that-channel-a-forced-cutoff
  @Test func `a helper holding stdout makes that channel a forced cutoff`() async throws {
    let run = try PipedRun()
    defer { run.close() }
    await run.start()
    try run.say(Data("before\n".utf8), on: .stdout)

    // The leader exits; its helper still holds both output pipes.
    await run.drains.finish(with: .exited(0), group: 0)
    await run.clock.advance(by: .milliseconds(250), onceParked: 1)
    await run.drains.settled()

    let bytes = await run.collected().reduce(into: Data()) { bytes, event in
      if case let .output(.stdout, chunk) = event {
        bytes.append(chunk)
      }
    }
    let endings = await run.drains.endings()
    #expect(endings[.stdout] == .forcedCutoff, "cowork stopped listening; nobody saw an eof")
    #expect(endings[.stdout]?.isCompleteSuffix == false)
    #expect(bytes == Data("before\n".utf8), "what it said before exiting is still kept")
  }

  // @use-case:end records.output.a-held-pipe-is-a-cutoff-not-an-ending#unit-tests.a-helper-holding-stdout-makes-that-channel-a-forced-cutoff

  // @use-case:records.output.a-held-pipe-is-a-cutoff-not-an-ending#unit-tests.a-channel-that-reached-end-of-file-in-the-same-run-still-reads-eof
  @Test func `a channel that reached end of file in the same run still reads eof`() async throws {
    let run = try PipedRun()
    defer { run.close() }
    await run.start()
    // stdout is closed before the helper exists, so its end of file is the
    // leader's own; the helper inherits stderr and holds it open.
    try run.say(Data("out\n".utf8), on: .stdout)
    try run.stdout.fileHandleForWriting.close()
    await run.readerEnded(.stdout)

    await run.drains.finish(with: .exited(0), group: 0)
    await run.clock.advance(by: .milliseconds(250), onceParked: 1)
    await run.drains.settled()

    let endings = await run.drains.endings()
    #expect(endings[.stdout] == .eof)
    #expect(endings[.stderr] == .forcedCutoff)
  }

  // @use-case:end records.output.a-held-pipe-is-a-cutoff-not-an-ending#unit-tests.a-channel-that-reached-end-of-file-in-the-same-run-still-reads-eof

  // @use-case:records.output.a-held-pipe-is-a-cutoff-not-an-ending#unit-tests.a-channel-still-open-has-no-ending-to-state
  @Test func `a channel still open has no ending to state`() async throws {
    let pipe = Pipe()
    let reader = try ProcessPipeReader(pipe.fileHandleForReading)
    let output = MockHeldProcessOutput()
    try pipe.fileHandleForWriting.write(contentsOf: Data("hello".utf8))
    await reader.start(into: output, as: .stdout, completed: {})
    await output.waitUntilSending()
    #expect(await reader.howItEnded() == nil)
    _ = await reader.finishReading()
    await output.resume()
    await reader.joined()
    #expect(await reader.howItEnded() == .forcedCutoff)
    try pipe.fileHandleForWriting.close()
  }

  // @use-case:end records.output.a-held-pipe-is-a-cutoff-not-an-ending#unit-tests.a-channel-still-open-has-no-ending-to-state

  // @use-case:records.output.a-held-pipe-is-a-cutoff-not-an-ending#unit-tests.a-closed-writer-is-a-clean-end-of-file
  @Test func `a closed writer is a clean end of file`() async throws {
    let pipe = Pipe()
    let reader = try ProcessPipeReader(pipe.fileHandleForReading)
    let output = MockHeldProcessOutput()
    try pipe.fileHandleForWriting.close()
    await reader.start(into: output, as: .stdout, completed: {})
    await reader.joined()
    #expect(await reader.howItEnded() == .eof)
  }
  // @use-case:end records.output.a-held-pipe-is-a-cutoff-not-an-ending#unit-tests.a-closed-writer-is-a-clean-end-of-file
}
