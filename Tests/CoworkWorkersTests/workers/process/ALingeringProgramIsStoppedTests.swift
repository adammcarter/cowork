import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The fake a launcher test stops must end the way a real run does: by signal,
/// at once, however long its script says it lingers. The real stop's TERM,
/// grace and KILL are proven in StoppingEndsTheProcessGroupTests on a made-up
/// process table; a real lingering worker is the end-to-end runner's to stop
/// (scripts/tests/e2e/run.py cancel).
@Suite("workers.process.a-lingering-program-is-stopped", .timeLimit(.minutes(1)))
struct ALingeringProgramIsStoppedTests {
  // @use-case:workers.process.a-lingering-program-is-stopped#unit-tests.a-program-that-lingers-is-stopped-and-ends-by-signal
  @Test func `a program that lingers is stopped and ends by signal`() async throws {
    let clock = ManualClock()
    let start = clock.now
    let spawner = MockSpawner(fallback: MockSpawner.Script(lingers: .seconds(30)), clock: clock)
    let handle = try await spawner.spawn(ProcessSpec(
      executable: "/fake",
      arguments: [],
      environment: [:],
    ))

    await handle.stop(gracePeriod: .milliseconds(100))
    let ending = await drain(handle.events).ending

    #expect(clock.now == start, "the stop did not wait out the linger")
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
