import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport

@Suite("workers.process.output-waits-for-its-consumer")
struct OutputWaitsForItsConsumerTests {
  // @use-case:workers.process.output-waits-for-its-consumer#unit-tests.a-paused-consumer-backpressures-the-worker-and-resuming-loses-no-bytes
  @Test(arguments: [
    1,
    2,
    3,
  ])
  func `a paused consumer backpressures the worker and resuming loses no bytes`(streams: Int)
    async throws
  {
    let root = try TemporaryRoot()
    let process = try await spawn(root, streams: streams)
    defer { _ = kill(-process.pid, SIGKILL) }
    #expect(await eventually {
      FileManager.default.fileExists(atPath: root.url.appending(path: "ready").path)
    })
    try await Task.sleep(for: .milliseconds(250))
    #expect(
      !FileManager.default.fileExists(atPath: root.url.appending(path: "done").path),
      "a worker cannot finish eight MiB while its consumer takes nothing",
    )
    var count = 0
    var ending: ProcessEvent?
    for await event in process.events {
      if case let .output(_, data) = event {
        #expect(ending == nil)
        #expect(data.allSatisfy { $0 == 120 })
        count += data.count
      } else {
        ending = event
      }
    }
    #expect(count == 8 * 1024 * 1024)
    #expect(ending == .exited(0))
  }

  // @use-case:end workers.process.output-waits-for-its-consumer#unit-tests.a-paused-consumer-backpressures-the-worker-and-resuming-loses-no-bytes

  // @use-case:workers.process.output-waits-for-its-consumer#unit-tests.stop-finishes-with-a-stalled-consumer-and-preserves-bounded-queued-bytes
  @Test func `stop finishes with a stalled consumer and preserves bounded queued bytes`(
  ) async throws {
    let root = try TemporaryRoot()
    let process = try await spawn(root, streams: 3)
    defer { _ = kill(-process.pid, SIGKILL) }
    #expect(await eventually {
      FileManager.default.fileExists(atPath: root.url.appending(path: "ready").path)
    })
    try await Task.sleep(for: .milliseconds(100))
    let finished = Observed<Bool>()
    let stopping = Task {
      await process.stop(gracePeriod: .zero)
      await finished.put(true)
    }
    // What this proves is that the stop RETURNS at all while a consumer is
    // stalled — without it the stop waits on that consumer forever. So the
    // bound only has to be finite, and one second was a number from an idle
    // machine: under the whole suite, with three streams still pouring out,
    // the stop lands a little later and the test called the product broken.
    #expect(await eventually { await finished.value == true })
    var bytes = 0
    var ending: ProcessEvent?
    for await event in process.events {
      if case let .output(_, data) = event {
        #expect(ending == nil)
        bytes += data.count
      } else {
        ending = event
      }
    }
    await stopping.value
    #expect(bytes > 0)
    #expect(bytes <= 1024 * 1024 + 2 * 64 * 1024, "the queue includes at most two in-flight reads")
    #expect(ending != nil)
  }
  // @use-case:end workers.process.output-waits-for-its-consumer#unit-tests.stop-finishes-with-a-stalled-consumer-and-preserves-bounded-queued-bytes
}

private extension OutputWaitsForItsConsumerTests {
  func spawn(_ root: TemporaryRoot, streams: Int) async throws -> any ProcessHandle {
    try await ProcessSpawner().spawn(ProcessSpec(
      executable: "/usr/bin/python3",
      arguments: [
        "-c",
        Self.writer,
        root.url.path,
        String(streams),
      ],
      environment: [:],
    ))
  }

  static let writer = """
  import os, pathlib, sys
  root = pathlib.Path(sys.argv[1]); streams = int(sys.argv[2])
  (root / 'ready').touch()
  for index in range(128):
      fd = (1 + index % 2) if streams == 3 else streams
      data = b'x' * 65536
      while data:
          data = data[os.write(fd, data):]
  (root / 'done').touch()
  """
}
