import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// What every `ProcessSpawning` adopter must do, proven on the real spawner and
/// the fake alike, so a launcher test that runs on the fake is proving
/// something true of a real process.
@Suite("workers.process.a-lingering-program-is-stopped")
struct ALingeringProgramIsStoppedTests {
  enum Adopter: CaseIterable, CustomTestStringConvertible {
    case real
    case fake

    var testDescription: String {
      "\(self)"
    }
  }

  // @use-case:workers.process.a-lingering-program-is-stopped#unit-tests.a-program-that-lingers-is-stopped-and-ends-by-signal
  @Test(arguments: Adopter.allCases)
  func `a program that lingers is stopped and ends by signal`(adopter: Adopter) async throws {
    let lingerSeconds = 30
    let stage = try Stage(adopter, lingerSeconds: lingerSeconds)
    let handle = try await stage.spawner.spawn(stage.spec)
    let started = ContinuousClock.now
    await handle.stop(gracePeriod: .milliseconds(100))
    let ending = await drain(handle).ending
    // Measured against the linger, not the clock. What this proves is that the
    // stop ended the program rather than the test outlasting it, so the bound
    // only has to be comfortably short of thirty seconds — five was a figure
    // from one fast machine, and a slower one took 5.9.
    #expect(ContinuousClock.now - started < .seconds(lingerSeconds / 2))
    if case .signalled = ending {} else {
      Issue.record("expected a signal ending, got \(String(describing: ending))")
    }
  }
  // @use-case:end workers.process.a-lingering-program-is-stopped#unit-tests.a-program-that-lingers-is-stopped-and-ends-by-signal
}

// MARK: - Helpers

private extension ALingeringProgramIsStoppedTests {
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
