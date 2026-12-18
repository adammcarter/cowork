import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// What every run's events must do, proven on the real output path (the drains
/// a running process reads its pipes through, fed from in-process pipes) and
/// on the fake alike, so a launcher test that runs on the fake is proving
/// something true of a real run. A real child's pipes are the end-to-end
/// runner's and the detached journey's to prove.
@Suite("workers.process.both-streams-arrive-and-the-ending-comes-last", .timeLimit(.minutes(1)))
struct BothStreamsArriveAndTheEndingComesLastTests {
  enum Source: CaseIterable, CustomTestStringConvertible {
    case pipes
    case fake

    var testDescription: String {
      "\(self)"
    }
  }

  // @use-case:workers.process.both-streams-arrive-and-the-ending-comes-last#unit-tests.stdout-and-stderr-arrive-on-their-own-streams-and-the-ending-comes-last
  @Test(arguments: Source.allCases)
  func `stdout and stderr arrive on their own streams and the ending comes last`(
    source: Source,
  ) async throws {
    let events = try await run(source, stdout: "out", stderr: "err", exit: 3)
    let drained = await drain(events)
    #expect(drained.stdout == Data("out".utf8))
    #expect(drained.stderr == Data("err".utf8))
    #expect(drained.ending == .exited(3))
    #expect(drained.endingWasLast)
  }

  // @use-case:end workers.process.both-streams-arrive-and-the-ending-comes-last#unit-tests.stdout-and-stderr-arrive-on-their-own-streams-and-the-ending-comes-last

  // @use-case:workers.process.both-streams-arrive-and-the-ending-comes-last#unit-tests.the-events-stream-finishes-after-the-ending-and-reads-nothing-further
  @Test(arguments: Source.allCases)
  func `the events stream finishes after the ending, and reads nothing further`(
    source: Source,
  ) async throws {
    let events = try await run(source, stdout: "x")
    _ = await drain(events)
    var again = 0
    for await _ in events {
      again += 1
    }
    #expect(again == 0)
  }
  // @use-case:end workers.process.both-streams-arrive-and-the-ending-comes-last#unit-tests.the-events-stream-finishes-after-the-ending-and-reads-nothing-further
}

// MARK: - Helpers

private extension BothStreamsArriveAndTheEndingComesLastTests {
  struct Drained {
    var stdout = Data()
    var stderr = Data()
    var ending: ProcessEvent?
    var endingWasLast = true
  }

  /// A run that says `stdout` and `stderr`, closes both, and exits.
  func run(
    _ source: Source,
    stdout: String = "",
    stderr: String = "",
    exit: Int32 = 0,
  ) async throws -> AsyncStream<ProcessEvent> {
    switch source {
    case .fake:
      let spawner = MockSpawner(fallback: MockSpawner.Script(
        stdout: Data(stdout.utf8),
        stderr: Data(stderr.utf8),
        ending: .exited(exit),
      ))
      let spec = ProcessSpec(executable: "/fake", arguments: [], environment: [:])
      return try await spawner.spawn(spec).events
    case .pipes:
      let run = try PipedRun()
      await run.start()
      try run.say(Data(stdout.utf8), on: .stdout)
      try run.say(Data(stderr.utf8), on: .stderr)
      try run.closeOutput()
      await run.drains.finish(with: .exited(exit), group: 0)
      return run.events
    }
  }

  func drain(_ events: AsyncStream<ProcessEvent>) async -> Drained {
    var drained = Drained()
    for await event in events {
      switch event {
      case let .output(.stdout, data):
        drained.stdout.append(data)
        if drained.ending != nil {
          drained.endingWasLast = false
        }
      case let .output(.stderr, data):
        drained.stderr.append(data)
        if drained.ending != nil {
          drained.endingWasLast = false
        }
      case .exited, .signalled:
        drained.ending = event
      }
    }
    return drained
  }
}
