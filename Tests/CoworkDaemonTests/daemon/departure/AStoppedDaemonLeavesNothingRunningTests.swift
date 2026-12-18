import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A record that says running about a worker nobody owns is the worst thing a
/// listing can contain: it is indistinguishable from work in flight, and it
/// stays that way until something sweeps it.
@Suite("daemon.departure.a-stopped-daemon-leaves-nothing-running")
struct AStoppedDaemonLeavesNothingRunningTests {
  // @use-case:daemon.departure.a-stopped-daemon-leaves-nothing-running#unit-tests.three-started-and-two-inherited-all-have-an-ending-once-it-has-gone
  @Test func `three started and two inherited all have an ending once it has gone`() async throws {
    let stage = try DaemonStage()
    let inherited = try await InheritedWorkers(
      [stage.leftRunning(8, session: "s_gone"), stage.leftRunning(9, session: "s_gone")],
      records: stage.records,
    )
    defer { Task { await inherited.stop() } }
    let running = stage.start()
    #expect(await eventually { await stage.daemon.attachments.liveCount == 2 })
    let session = await stage.attach(stage.hello())
    #expect(await eventually { await session.greeting != nil })
    for number in 1 ... 3 {
      await session.ask(.start(stage.request(number), row: "c"))
    }
    #expect(await eventually { await stage.daemon.attachments.liveCount == 5 })

    #expect(await stage.stop(running) == .stopped)

    #expect(await stage.stillRunning().isEmpty)
    #expect(try await stage.records.uncompleted().isEmpty)
    #expect(try await stage.records.list().count == 5)
  }

  // @use-case:end daemon.departure.a-stopped-daemon-leaves-nothing-running#unit-tests.three-started-and-two-inherited-all-have-an-ending-once-it-has-gone

  // @use-case:daemon.departure.a-stopped-daemon-leaves-nothing-running#unit-tests.a-legacy-dispatch-without-signal-authority-is-reconciled-honestly
  @Test func `a legacy dispatch without signal authority is reconciled honestly`()
    async throws
  {
    let stage = try DaemonStage()
    try await stage.records.create(stage.leftRunning(9, session: "s_gone"))
    let running = stage.start()
    #expect(await eventually { await stage.journal.noted("accept") })

    #expect(await stage.stop(running) == .stopped)

    let ending = try await stage.records.read(DaemonStage.id(9))?.ending
    #expect(ending?.state == .lost)
    #expect(try await stage.records.read(DaemonStage.id(9))?.completion?.processObserved == false)
  }

  // @use-case:end daemon.departure.a-stopped-daemon-leaves-nothing-running#unit-tests.a-legacy-dispatch-without-signal-authority-is-reconciled-honestly

  // @use-case:daemon.departure.a-stopped-daemon-leaves-nothing-running#unit-tests.a-daemon-that-retires-rather-than-stopping-also-leaves-nothing-running
  @Test func `a daemon that retires rather than stopping also leaves nothing running`()
    async throws
  {
    let stage = try DaemonStage()
    let (running, departed) = stage.startWatched()
    let session = await stage.attach(stage.hello())
    #expect(await eventually { await session.greeting != nil })
    await session.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually { await stage.daemon.attachments.liveCount == 1 })
    await stage.daemon.attachments.launchComplete(DaemonStage.id(1))

    await stage.daemon.attachments.retire(because: "a newer cowork is installed")
    await stage.finish(0)
    #expect(await turning(stage.clock, until: { await departed.hasGone }))

    #expect(await running.value == .retired("a newer cowork is installed"))
    #expect(await stage.stillRunning().isEmpty)
    #expect(try await stage.records.uncompleted().isEmpty)
  }

  // @use-case:end daemon.departure.a-stopped-daemon-leaves-nothing-running#unit-tests.a-daemon-that-retires-rather-than-stopping-also-leaves-nothing-running

  // @use-case:daemon.departure.a-stopped-daemon-leaves-nothing-running#unit-tests.a-daemon-that-held-nothing-leaves-nothing-changed
  @Test func `a daemon that held nothing leaves nothing changed`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    #expect(await eventually { await stage.journal.noted("accept") })

    #expect(await stage.stop(running) == .stopped)

    #expect(try await stage.records.list().isEmpty)
  }
  // @use-case:end daemon.departure.a-stopped-daemon-leaves-nothing-running#unit-tests.a-daemon-that-held-nothing-leaves-nothing-changed
}
