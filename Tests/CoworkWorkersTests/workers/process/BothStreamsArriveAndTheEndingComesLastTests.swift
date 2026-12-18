import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// What every `ProcessSpawning` adopter must do, proven on the real spawner and
/// the fake alike, so a launcher test that runs on the fake is proving
/// something true of a real process.
@Suite("workers.process.both-streams-arrive-and-the-ending-comes-last")
struct BothStreamsArriveAndTheEndingComesLastTests {
  enum Adopter: CaseIterable, CustomTestStringConvertible {
    case real
    case fake

    var testDescription: String {
      "\(self)"
    }
  }

  // @use-case:workers.process.both-streams-arrive-and-the-ending-comes-last#unit-tests.stdout-and-stderr-arrive-on-their-own-streams-and-the-ending-comes-last
  @Test(arguments: Adopter.allCases)
  func `stdout and stderr arrive on their own streams and the ending comes last`(
    adopter: Adopter,
  ) async throws {
    let stage = try Stage(adopter, stdout: "out", stderr: "err", exit: 3)
    let handle = try await stage.spawner.spawn(stage.spec)
    let drained = await drain(handle)
    #expect(drained.stdout == Data("out".utf8))
    #expect(drained.stderr == Data("err".utf8))
    #expect(drained.ending == .exited(3))
    #expect(drained.endingWasLast)
  }

  // @use-case:end workers.process.both-streams-arrive-and-the-ending-comes-last#unit-tests.stdout-and-stderr-arrive-on-their-own-streams-and-the-ending-comes-last

  // @use-case:workers.process.both-streams-arrive-and-the-ending-comes-last#unit-tests.the-events-stream-finishes-after-the-ending-and-reads-nothing-further
  @Test(arguments: Adopter.allCases)
  func `the events stream finishes after the ending, and reads nothing further`(
    adopter: Adopter,
  ) async throws {
    let stage = try Stage(adopter, stdout: "x")
    let handle = try await stage.spawner.spawn(stage.spec)
    _ = await drain(handle)
    var again = 0
    for await _ in handle.events {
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

  struct Stage {
    let spawner: any ProcessSpawning
    let spec: ProcessSpec
    let root: TemporaryRoot?

    init(
      _ adopter: Adopter,
      stdout: String? = nil,
      stderr: String? = nil,
      exit: Int32 = 0,
      lingerSeconds: Int = 0,
      missing: Bool = false,
    ) throws {
      switch adopter {
      case .real:
        let root = try TemporaryRoot()
        self.root = root
        if missing {
          spec = ProcessSpec(executable: "/no/such/program", arguments: [], environment: [:])
        } else {
          let harness = try FakeHarness(
            in: root, stdout: stdout, stderr: stderr, exit: exit, sleepSeconds: lingerSeconds,
          )
          spec = ProcessSpec(
            executable: harness.executable, arguments: [], environment: ["PATH": "/usr/bin:/bin"],
          )
        }
        spawner = ProcessSpawner()
      case .fake:
        root = nil
        spec = ProcessSpec(
          executable: missing ? "/no/such/program" : "/fake",
          arguments: [],
          environment: [:],
        )
        spawner = MockSpawner(fallback: MockSpawner.Script(
          stdout: Data((stdout ?? "").utf8),
          stderr: Data((stderr ?? "").utf8),
          ending: .exited(exit),
          lingers: .seconds(lingerSeconds),
          refusal: missing ? .noSuchExecutable("/no/such/program") : nil,
        ))
      }
    }
  }

  func drain(_ handle: any ProcessHandle) async -> Drained {
    var drained = Drained()
    for await event in handle.events {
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
