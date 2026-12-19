import CoworkContract
import CoworkRecords
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// Output on the parts a running process reads its child through, with the
/// test pouring eight MiB where the child would. The run says when a read has
/// to wait for its consumer, so the pause is seen, not slept on.
@Suite("workers.process.output-waits-for-its-consumer", .timeLimit(.minutes(1)))
struct OutputWaitsForItsConsumerTests {
  static let chunks = 128

  // @use-case:workers.process.output-waits-for-its-consumer#unit-tests.a-paused-consumer-backpressures-the-worker-and-resuming-loses-no-bytes
  @Test(arguments: [
    [WorkerStream.stdout],
    [.stderr],
    [.stdout, .stderr],
  ])
  func `a paused consumer backpressures the worker and resuming loses no bytes`(
    streams: [WorkerStream],
  ) async throws {
    let run = try PipedRun()
    defer { run.close() }
    await run.start()
    try run.pour(Self.chunks, on: streams)

    await run.backpressured()
    #expect(
      run.counts.count("written") == 0,
      "a worker cannot finish eight MiB while its consumer takes nothing",
    )

    let consuming = Task { await run.collected() }
    await run.counts.reach("written", 1)
    try run.closeOutput()
    await run.drains.finish(with: .exited(0), group: 0)
    let events = await consuming.value

    let bytes = events.reduce(into: 0) { count, event in
      if case let .output(_, data) = event {
        #expect(data.allSatisfy { $0 == 120 })
        count += data.count
      }
    }
    #expect(bytes == 8 * 1024 * 1024)
    #expect(events.last == .exited(0))
  }

  // @use-case:end workers.process.output-waits-for-its-consumer#unit-tests.a-paused-consumer-backpressures-the-worker-and-resuming-loses-no-bytes

  // @use-case:workers.process.output-waits-for-its-consumer#unit-tests.stop-finishes-with-a-stalled-consumer-and-preserves-bounded-queued-bytes
  @Test func `stop finishes with a stalled consumer and preserves bounded queued bytes`(
  ) async throws {
    let run = try PipedRun()
    defer { run.close() }
    await run.start()
    try run.pour(Self.chunks, on: [.stdout, .stderr])
    await run.backpressured()

    // The stop a running process makes; the consumer never reads.
    await run.drains.stopping()
    await run.input.close()
    await run.drains.finish(with: .signalled(SIGTERM), group: 0)
    await run.clock.advance(by: .milliseconds(250), onceParked: 1)
    await run.drains.settled()
    await run.counts.reach("writer gone", 1)

    let events = await run.collected()
    let bytes = events.reduce(into: 0) { count, event in
      if case let .output(_, data) = event {
        count += data.count
      }
    }
    #expect(bytes > 0)
    #expect(bytes <= 1024 * 1024 + 2 * 64 * 1024, "the queue includes at most two in-flight reads")
    #expect(events.last == .signalled(SIGTERM))
  }
  // @use-case:end workers.process.output-waits-for-its-consumer#unit-tests.stop-finishes-with-a-stalled-consumer-and-preserves-bounded-queued-bytes
}
