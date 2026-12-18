import CoworkRecords
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.process.descendant-pipes-have-a-drain-bound", .timeLimit(.minutes(1)))
struct DescendantPipesHaveADrainBoundTests {
  // @use-case:workers.process.descendant-pipes-have-a-drain-bound#unit-tests.a-suspended-small-send-leaves-room-to-preserve-the-next-pipe-chunk
  @Test(arguments: [
    1,
    30,
    4096,
  ])
  func `a suspended small send leaves room to preserve the next pipe chunk`(
    count: Int,
  ) async throws {
    let pipe = Pipe()
    let reader = try ProcessPipeReader(pipe.fileHandleForReading)
    let output = MockHeldProcessOutput()
    let prefix = Data(repeating: 97, count: count)
    let suffix = Data(repeating: 98, count: 4096)
    try pipe.fileHandleForWriting.write(contentsOf: prefix)
    await reader.start(into: output, as: .stdout, completed: {})
    await output.waitUntilSending()
    try pipe.fileHandleForWriting.write(contentsOf: suffix)
    let final = await reader.finishReading()
    await output.resume()
    await reader.joined()
    #expect(await output.bytes == prefix)
    #expect(final == suffix)
    try pipe.fileHandleForWriting.close()
  }

  // @use-case:end workers.process.descendant-pipes-have-a-drain-bound#unit-tests.a-suspended-small-send-leaves-room-to-preserve-the-next-pipe-chunk

  // @use-case:workers.process.descendant-pipes-have-a-drain-bound#unit-tests.settlement-preserves-pipe-bytes-before-reader-tasks-get-a-turn
  @Test(arguments: [
    0,
    30,
    4096,
  ])
  func `settlement preserves pipe bytes before reader tasks get a turn`(count: Int) async throws {
    let stdout = Pipe()
    let stderr = Pipe()
    let stdin = Pipe()
    let output = ProcessOutputQueue()
    let input = try StdinDelivery(writer: StdinWriter(stdin.fileHandleForWriting))
    let clock = ManualClock()
    let drains = try Drains(
      output: output,
      stdout: stdout.fileHandleForReading,
      stderr: stderr.fileHandleForReading,
      input: input,
      clock: clock,
    )
    let bytes = Data((0 ..< count).map { UInt8(truncatingIfNeeded: $0) })
    try stdout.fileHandleForWriting.write(contentsOf: bytes)
    try stderr.fileHandleForWriting.write(contentsOf: bytes.reversed())
    // Keep writers open and withhold reader startup, the extreme schedule in
    // which the exit deadline gets its actor turn before either reader does.
    await drains.finish(with: .exited(3), group: 0)
    // Neither pipe has closed, so only the drain allowance ends the run.
    await clock.advance(by: .milliseconds(249), onceParked: 1)
    #expect(clock.sleeping == 1, "the allowance is not over a millisecond early")
    clock.advance(by: .milliseconds(1))
    await drains.settled()
    await drains.start()
    var captured: [WorkerStream: Data] = [:]
    var endings: [ProcessEvent] = []
    while let event = await output.next() {
      if case let .output(stream, chunk) = event {
        #expect(endings.isEmpty)
        captured[stream, default: Data()].append(chunk)
      } else {
        endings.append(event)
      }
    }
    #expect(captured[.stdout, default: Data()] == bytes)
    #expect(captured[.stderr, default: Data()] == Data(bytes.reversed()))
    #expect(endings == [
      .exited(3),
    ])
    try stdout.fileHandleForWriting.close()
    try stderr.fileHandleForWriting.close()
    try stdin.fileHandleForReading.close()
  }

  // @use-case:end workers.process.descendant-pipes-have-a-drain-bound#unit-tests.settlement-preserves-pipe-bytes-before-reader-tasks-get-a-turn

  // @use-case:workers.process.descendant-pipes-have-a-drain-bound#unit-tests.leader-exit-finishes-despite-inherited-descendant-pipes
  @Test(arguments: [
    "/bin/sleep 60 & exit 0",
    "echo before; /bin/sleep 60 & exit 0",
  ])
  func `leader exit finishes despite inherited descendant pipes`(script: String) async throws {
    let spawner: any ProcessSpawning = ProcessSpawner()
    let process = try await spawner.spawn(ProcessSpec(
      executable: "/bin/sh",
      arguments: [
        "-c",
        script,
      ],
      environment: [:],
    ))
    defer { _ = kill(-process.pid, SIGKILL) }
    let observed = Observed<[ProcessEvent]>()
    let consuming = Task {
      var events: [ProcessEvent] = []
      for await event in process.events {
        events.append(event)
      }
      await observed.put(events)
    }
    #expect(
      // The descendant holds a 60 second sleep, so any bound well under that
      // proves the drain did not wait for it. A bound near the 250 ms
      // allowance measures the machine's load instead.
      await eventually(within: .seconds(10)) { await observed.value != nil },
      "exit must settle on the drain allowance rather than waiting for the descendant",
    )
    _ = kill(-process.pid, SIGKILL)
    await consuming.value
    let events = try #require(await observed.value)
    #expect(events.last == .exited(0))
    if script.hasPrefix("echo") {
      let bytes = events.reduce(into: Data()) { result, event in
        if case let .output(.stdout, chunk) = event {
          result.append(chunk)
        }
      }
      #expect(bytes == Data("before\n".utf8))
    }
  }
  // @use-case:end workers.process.descendant-pipes-have-a-drain-bound#unit-tests.leader-exit-finishes-despite-inherited-descendant-pipes
}
