//: @use-case:daemon.inheritance.the_age_sweep_runs_once_at_startup
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWire

/// A machine that comes back after a fortnight off has a root full of expired
/// transcripts and no seal coming. The sweep runs once, at startup, in the
/// window before any session may attach — once per session would be a sweep
/// running beside somebody's live launches.
@Suite("daemon.inheritance.the_age_sweep_runs_once_at_startup")
struct TheAgeSweepRunsOnceAtStartupTests {
  @Test func `what ended longer ago than is kept is gone, and fresher records stay`()
    async throws
  {
    let stage = try DaemonStage(keeping: .seconds(14 * 24 * 60 * 60))
    try await stage.put(1, endedAgo: 20 * 24 * 60 * 60, on: stage)
    try await stage.put(2, endedAgo: 15 * 24 * 60 * 60, on: stage)
    try await stage.put(3, endedAgo: 24 * 60 * 60, on: stage)

    let running = stage.start()
    #expect(await eventually { await stage.journal.noted("accept") })

    let kept = try await stage.records.list().map(\.id)
    #expect(kept == [DaemonStage.id(3)])
    await stage.stop(running)
  }

  @Test func `a record still running is never swept, whatever its age`() async throws {
    let stage = try DaemonStage(keeping: .seconds(60))
    let inherited = try await InheritedWorkers([
      stage.leftRunning(1, startedAt: Date(timeIntervalSince1970: 0)),
    ], records: stage.records)
    defer { Task { await inherited.stop() } }

    let running = stage.start()
    #expect(await eventually { await stage.journal.noted("accept") })

    #expect(try await stage.records.list().map(\.id) == [DaemonStage.id(1)])
    #expect(await stage.daemon.attachments.liveCount == 1)
    await stage.stop(running)
  }

  @Test func `a record that expires after startup survives every session that attaches`()
    async throws
  {
    let stage = try DaemonStage(keeping: .seconds(14 * 24 * 60 * 60))
    let running = stage.start()
    #expect(await eventually { await stage.journal.noted("accept") })
    try await stage.put(1, endedAgo: 20 * 24 * 60 * 60, on: stage)

    for number in 1 ... 3 {
      let session = await stage.attach(stage.hello(session: "s_\(number)"))
      #expect(await eventually { await session.greeting != nil })
    }

    #expect(
      try await stage.records.list().map(\.id) == [DaemonStage.id(1)],
      "attaching sessions sweep nothing",
    )
    await stage.stop(running)
  }

  @Test func `a root with nothing in it is swept without complaint`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    #expect(await eventually { await stage.journal.noted("accept") })

    #expect(try await stage.records.list().isEmpty)
    await stage.stop(running)
  }
}

// MARK: - Helpers

private extension DaemonStage {
  /// A dispatch that ended this many seconds before the daemon's clock now
  /// reads.
  func put(_ number: Int, endedAgo seconds: Double, on stage: DaemonStage) async throws {
    let now = stage.clock.date
    try await records.create(
      Record(
        id: DaemonStage.id(number),
        backend: "c",
        intent: "an old one",
        origin: Origin(session: "s_one"),
        startedAt: now.addingTimeInterval(-seconds - 1),
      ),
    )
    try await records.end(
      DaemonStage.id(number),
      with: Ending(state: .succeeded, at: now.addingTimeInterval(-seconds), exitStatus: 0),
    )
    try await records.complete(
      DaemonStage.id(number),
      with: Completion(at: now.addingTimeInterval(-seconds), processObserved: true),
    )
  }
}

//: @use-case:end daemon.inheritance.the_age_sweep_runs_once_at_startup
