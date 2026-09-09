//: @use-case:daemon.inheritance.the_age_sweep_runs_once_at_startup
import CoworkConfig
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A machine that comes back after a fortnight off has a root full of expired
/// transcripts and no seal coming. The sweep runs once, at startup, in the
/// window before any session may attach — once per session would be a sweep
/// running beside somebody's live launches.
@Suite("daemon.inheritance.the_age_sweep_runs_once_at_startup")
struct TheAgeSweepRunsOnceAtStartupTests {
  @Test func `startup retains unresolved and claimed evidence under both retention rules`(
  ) async throws {
    let fixture = try RetentionFixture(ceiling: 0)
    let now = Date()
    let old = now.addingTimeInterval(-60)
    let resolved = Completion(at: old, processObserved: true)
    let unknown = Completion(at: old, processObserved: false)
    let noted = Completion(at: old, processObserved: true, notes: ["cleanup unproven"])
    let good = try await fixture.put(1, sealedAt: old, completion: resolved)
    let held = try await fixture.put(2, sealedAt: old, completion: resolved)
    let unfinished = try await fixture.put(3, sealedAt: old, completion: nil)
    let unobserved = try await fixture.put(4, sealedAt: old, completion: unknown)
    let unresolved = try await fixture.put(5, sealedAt: old, completion: noted)
    let lock = try await FileLock().takeOwnership(at: fixture.root.url
      .appending(path: ".draining/\(held.value)").path)
    await StartupOutputRetention(records: fixture.records, output: fixture.output)
      .sweep(before: now)
    #expect(try await fixture.output.read(.stdout, of: good).bytes.isEmpty)
    for id in [held, unfinished, unobserved, unresolved] {
      #expect(try await fixture.output.read(.stdout, of: id).bytes.count == 10)
    }
    #expect(try await fixture.records.list().count == 5)
    await lock.release()
  }

  @Test func `startup applies configured transcript TTL and byte ceiling together`() async throws {
    let now = ManualClock().date
    let clock = ManualClock(now: now)
    let loaded = try #require(V1Loader().load([
      "schema": .integer(1),
      "retention": .table(["ttl_seconds": .integer(60)]),
    ]).configuration)
    let stage = try DaemonStage(afterwards: .loads(loaded), wall: clock)
    let fixture = try RetentionFixture(ceiling: 10)
    let complete = Completion(at: now, processObserved: true)
    let old = try await fixture.put(1, sealedAt: now.addingTimeInterval(-61), completion: complete)
    let recent = try await fixture.put(
      2,
      sealedAt: now.addingTimeInterval(-10),
      completion: complete,
    )
    let newest = try await fixture.put(3, sealedAt: now, completion: complete)
    let rig = DaemonRig(
      stage: stage,
      recordsPath: fixture.root.url.path,
      records: fixture.records,
      output: fixture.output,
    )
    let (running, _) = rig.start()
    let session = await rig.attach()
    #expect(await eventually { await session.greeting != nil })
    #expect(try await fixture.output.read(.stdout, of: old).bytes.isEmpty)
    #expect(try await fixture.output.read(.stdout, of: recent).bytes.isEmpty)
    #expect(try await fixture.output.read(.stdout, of: newest).bytes.count == 10)
    #expect(try await fixture.records.list().count == 3)
    await rig.stop(running)
  }

  @Test func `all history survives regardless of completion age`()
    async throws
  {
    let stage = try DaemonStage(keeping: .seconds(14 * 24 * 60 * 60))
    try await stage.put(1, endedAgo: 20 * 24 * 60 * 60, on: stage)
    try await stage.put(2, endedAgo: 15 * 24 * 60 * 60, on: stage)
    try await stage.put(3, endedAgo: 24 * 60 * 60, on: stage)

    let running = stage.start()
    #expect(await eventually { await stage.journal.noted("accept") })

    let kept = try await stage.records.list().map(\.id)
    #expect(kept == [DaemonStage.id(1), DaemonStage.id(2), DaemonStage.id(3)])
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
