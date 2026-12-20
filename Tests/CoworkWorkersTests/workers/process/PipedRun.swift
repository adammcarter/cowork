import CoworkContract
import CoworkRecords
import CoworkTransport
import Darwin
import Foundation
import TestSupport
@testable import CoworkWorkers

/// The parts a running process reads and feeds a child through (its drains,
/// output queue and stdin delivery) wired to in-process pipes, with the test
/// standing where the child would. What the child would write, the test
/// writes; what it would read, the test reads; its exit is the test's to say.
/// The clock runs the post-exit allowance and the process table answers the
/// group kill, so nothing here waits on the wall or touches a real process.
struct PipedRun {
  let stdout = Pipe()
  let stderr = Pipe()
  let stdin = Pipe()
  let clock = ManualClock()
  let processes = MockProcessTable()
  /// "waiting" each time output has to wait for its consumer.
  let counts = Tally()
  let output: ProcessOutputQueue
  let input: StdinDelivery
  let drains: Drains

  init() throws {
    let counts = counts
    output = ProcessOutputQueue { counts.add("waiting") }
    input = try StdinDelivery(feeding: stdin)
    drains = try Drains(
      output: output,
      stdout: stdout.fileHandleForReading,
      stderr: stderr.fileHandleForReading,
      input: input,
      clock: clock,
      signalling: processes,
      onReaderEnded: { counts.add("ended \($0)") },
    )
  }

  /// Starts reading, and feeding `task` to stdin, in the order a running
  /// process does.
  func start(stdin task: Data? = nil, keepOpen: Bool = false) async {
    await drains.start()
    await input.start(task, keepOpen: keepOpen)
  }

  /// The events in the unfolding a running process hands its consumer.
  var events: AsyncStream<ProcessEvent> {
    let output = output
    return AsyncStream(unfolding: { await output.next() })
  }

  /// Every event up to the end of the stream.
  func collected() async -> [ProcessEvent] {
    var events: [ProcessEvent] = []
    for await event in self.events {
      events.append(event)
    }
    return events
  }

  /// Writes as the child would. A write end a stopped run has closed refuses
  /// with an error rather than a SIGPIPE.
  func say(_ bytes: Data, on stream: WorkerStream) throws {
    try writer(stream).write(contentsOf: bytes)
  }

  /// The child closes its ends of both output pipes, as it does on exit when
  /// no descendant inherited them.
  func closeOutput() throws {
    try stdout.fileHandleForWriting.close()
    try stderr.fileHandleForWriting.close()
  }

  /// What stdin holds now, without waiting: the bytes, and whether the run's
  /// end of it is closed. Open, a read finds nothing more and says so.
  func takeStdin() -> (bytes: Data, closed: Bool) {
    let descriptor = stdin.fileHandleForReading.fileDescriptor
    _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
    var bytes = Data()
    var buffer = [UInt8](repeating: 0, count: 64 * 1024)
    while true {
      let count = read(descriptor, &buffer, buffer.count)
      if count > 0 {
        bytes.append(contentsOf: buffer[0 ..< count])
      } else if count < 0, errno == EINTR {
        continue
      } else {
        return (bytes, count == 0)
      }
    }
  }

  /// Reads stdin to its end, the way a slow child would, and returns what it
  /// read once the run closes it.
  func readStdinToEnd() async throws -> Data {
    var bytes = Data()
    for try await byte in stdin.fileHandleForReading.bytes {
      bytes.append(byte)
    }
    return bytes
  }

  /// Reads exactly `count` bytes of stdin, as a child that wants only that
  /// much would, and returns them; fewer only if stdin ends first.
  /// One read call at a time and never more than is still wanted, so nothing
  /// past `count` leaves the pipe.
  ///
  /// Nonblocking, suspending on readiness between reads: the bytes come from
  /// the run's own delivery task, so a read that blocked its thread could hold
  /// the last free thread of the cooperative pool that task needs. On a
  /// three-core runner, three of these at once stopped every test there was.
  func readStdin(count: Int) async throws -> Data {
    let descriptor = stdin.fileHandleForReading.fileDescriptor
    _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
    let waiter = Waiter()
    defer { Task { await Readiness.shared.release(waiter) } }
    var bytes = Data()
    var buffer = [UInt8](repeating: 0, count: max(count, 1))
    while bytes.count < count {
      let got = read(descriptor, &buffer, count - bytes.count)
      if got > 0 {
        bytes.append(contentsOf: buffer[0 ..< got])
      } else if got < 0, errno == EINTR {
        continue
      } else if got < 0, errno == EAGAIN,
                await Readiness.shared.readable(descriptor, as: waiter) == .ready
      {
        continue
      } else {
        break
      }
    }
    return bytes
  }

  /// Pours `chunks` of 64 KiB of "x" as a child would, waiting while a pipe
  /// is full: on stdout, stderr, or both in turn. Counts "written" once every
  /// byte went, and "writer gone" when it stops, whether or not they did.
  func pour(_ chunks: Int, on streams: [WorkerStream]) throws {
    let writers = try streams.map { try StdinWriter(writer($0)) }
    let counts = counts
    Task {
      defer { counts.add("writer gone") }
      let chunk = Data(repeating: 120, count: 64 * 1024)
      for index in 0 ..< chunks {
        do { try await writers[index % writers.count].write(chunk) } catch { return }
      }
      counts.add("written")
    }
  }

  /// Returns once the reader of `stream` has met its end of file.
  func readerEnded(_ stream: WorkerStream) async {
    await counts.reach("ended \(stream)", 1)
  }

  /// Returns once output has had to wait for its consumer `count` times.
  func backpressured(_ count: Int = 1) async {
    await counts.reach("waiting", count)
  }

  func writer(_ stream: WorkerStream) -> FileHandle {
    let handle = stream == .stdout ? stdout.fileHandleForWriting : stderr.fileHandleForWriting
    _ = fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1)
    return handle
  }

  /// Closes what the test still holds, once the run is over.
  func close() {
    try? stdout.fileHandleForWriting.close()
    try? stderr.fileHandleForWriting.close()
    try? stdin.fileHandleForReading.close()
  }
}
