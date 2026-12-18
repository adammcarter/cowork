import CoworkRecords
import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("daemon.inheritance.adopted-workers-are-observed-and-stopped", .timeLimit(.minutes(1)))
struct AdoptedWorkersAreObservedAndStoppedTests {
  // @use-case:daemon.inheritance.adopted-workers-are-observed-and-stopped#unit-tests.session-cancellation-escalates-to-the-inherited-process-group
  @Test func `session cancellation escalates to the inherited process group`() async throws {
    let stage = try DaemonStage()
    let launches = MockOrphaningLaunchers(
      records: stage.records,
      output: stage.output,
      script: "trap '' TERM; /bin/sleep 600 & echo $!; wait",
    )
    let old = DaemonRig(stage: stage, launchers: launches)
    let (one, _) = old.start()
    let session = await old.attach()
    await session.greeted()
    await session.ask(.start(stage.request(1, workspace: stage.root.url.path()), row: "c"))
    #expect(await eventually { await launches.handles.count == 1 })
    let process = try #require(await launches.processes.first)
    let child = try #require(await childPID(process))
    try #require(getpgid(process.pid) == process.pid, "the spawned worker owns its group")
    #expect(getpgid(child) == process.pid)
    await stage.lock.abandonAll()
    let successor = DaemonRig(stage: stage)
    let (two, _) = successor.start()
    let next = await successor.attach()
    await next.greeted()
    await next.ask(.cancel(DaemonStage.id(1)))
    // The leader ignores TERM; the two-second grace before KILL is the rig's
    // manual clock, turned while the real process is watched.
    #expect(await eventually {
      stage.clock.advance(by: .seconds(1))
      return await successor.daemon.attachments.liveCount == 0
    })
    #expect(await eventually { kill(process.pid, 0) != 0 })
    // A killed orphan may be a zombie until launchd reaps it. Kqueue reports
    // its exit directly, so the assertion does not confuse reaping with death.
    let exited = await within(.seconds(1)) { await Readiness.shared.exit(of: child, as: Waiter()) }
    if case .exited = exited {} else {
      Issue.record("adopted descendant must exit")
    }
    #expect(try await stage.records.read(DaemonStage.id(1))?.ending?.state == .cancelled)
    _ = kill(-process.pid, SIGKILL)
    await process.stop(gracePeriod: .zero)
    await successor.stop(two)
    await old.stop(one)
    await session.hangUp()
    await next.hangUp()
  }

  // @use-case:end daemon.inheritance.adopted-workers-are-observed-and-stopped#unit-tests.session-cancellation-escalates-to-the-inherited-process-group

  // @use-case:daemon.inheritance.adopted-workers-are-observed-and-stopped#unit-tests.the-grace-before-kill-is-the-launchs-own-clock
  @Test func `the grace before kill is the launch's own clock`() async throws {
    let stage = try DaemonStage()
    let clock = ManualClock()
    let processes = MockProcessTable()
    let leader = processes.start(ignoresTerm: true)
    let child = processes.start(group: leader, ignoresTerm: true)
    var record = stage.leftRunning(1)
    record.pid = leader
    record.processStartTime = processes.birth(of: leader)
    record.launchFiles = []
    try await stage.records.create(record)
    let handle = AdoptedLaunch(
      record: record,
      pid: leader,
      records: stage.records,
      output: stage.output,
      observing: processes,
      identifying: processes,
      signalling: processes,
      clock: clock,
      wall: clock,
    )

    let cancelling = Task { await handle.cancel() }
    await processes.delivered(SIGTERM, to: leader)
    await clock.parked(atLeast: 1)
    clock.advance(by: .milliseconds(1999))

    #expect(clock.sleeping == 1, "the grace is not over a millisecond early")
    #expect(!processes.wasDelivered(SIGKILL, to: leader))

    clock.advance(by: .milliseconds(1))
    await processes.delivered(SIGKILL, to: -leader)
    await cancelling.value

    #expect(processes.wasDelivered(SIGKILL, to: leader))
    #expect(!processes.isAlive(leader))
    #expect(!processes.isAlive(child))
    #expect(try await stage.records.read(record.id)?.ending?.state == .cancelled)
  }

  // @use-case:end daemon.inheritance.adopted-workers-are-observed-and-stopped#unit-tests.the-grace-before-kill-is-the-launchs-own-clock

  // @use-case:daemon.inheritance.adopted-workers-are-observed-and-stopped#unit-tests.a-pid-already-gone-at-adoption-gets-an-honest-ending
  @Test func `a pid already gone at adoption gets an honest ending`() async throws {
    let stage = try DaemonStage()
    let launches = MockOrphaningLaunchers(records: stage.records, output: stage.output)
    let old = DaemonRig(stage: stage, launchers: launches)
    let (one, _) = old.start()
    let session = await old.attach()
    await session.greeted()
    await session.ask(.start(
      stage.request(1, task: "0.01", workspace: stage.root.url.path()),
      row: "c",
    ))
    #expect(await eventually { await launches.handles.count == 1 })
    let process = try #require(await launches.processes.first)
    for await _ in process.events {}
    await stage.lock.abandonAll()
    let successor = DaemonRig(stage: stage)
    let (two, _) = successor.start()
    let next = await successor.attach()
    await next.greeted()
    #expect(await eventually { await (try? stage.records.read(DaemonStage.id(1)))?.ending != nil })
    let ending = try #require(try await stage.records.read(DaemonStage.id(1))?.ending)
    #expect(ending.state == .lost)
    #expect(ending.exitStatus == nil)
    #expect(ending.reason?.contains("identity") == true)
    await successor.stop(two)
    await old.stop(one)
    await session.hangUp()
    await next.hangUp()
  }

  // @use-case:end daemon.inheritance.adopted-workers-are-observed-and-stopped#unit-tests.a-pid-already-gone-at-adoption-gets-an-honest-ending

  // @use-case:daemon.inheritance.adopted-workers-are-observed-and-stopped#unit-tests.a-second-daemon-observes-or-stops-a-real-inherited-sleep
  @Test(arguments: [false, true])
  func `a second daemon observes or stops a real inherited sleep`(stop: Bool) async throws {
    let stage = try DaemonStage()
    let release = stage.root.url.appending(path: "release-adopted-worker")
    let launches = makeLaunchers(stage, stop: stop, release: release)
    let old = DaemonRig(stage: stage, launchers: launches)
    let (one, _) = old.start()
    let session = await old.attach()
    await session.greeted()
    await session.ask(.start(
      stage.request(1, task: "600", workspace: stage.root.url.path()),
      row: "c",
    ))
    #expect(await eventually { await launches.handles.count == 1 })
    let process = try #require(await launches.processes.first)
    #expect(kill(process.pid, 0) == 0)
    // The predecessor's settlement path remains disconnected. Only its locks
    // disappear, as they would when its process dies.
    await stage.lock.abandonAll()
    let readiness = Readiness()
    let successor = DaemonRig(stage: stage, observing: readiness)
    let (two, _) = successor.start()
    let nextSession = await successor.attach()
    await nextSession.greeted()
    await expectLiveAdoption(
      successor,
      readiness: readiness,
      process: process,
    )
    if stop {
      await successor.stop(two)
      #expect(
        await eventually { kill(process.pid, 0) != 0 },
        "successor stop must end the real pid",
      )
    } else {
      try Data().write(to: release)
      #expect(await eventually(within: .seconds(30)) {
        await (try? stage.records.read(DaemonStage.id(1)))?.ending != nil
      }, "successor must write the unobserved natural ending")
      let ending = try #require(try await stage.records.read(DaemonStage.id(1))?.ending)
      #expect(ending.state == .succeeded)
      #expect(ending.exitStatus == 0)
      #expect(ending.reason == "adopted process exited")
      await successor.stop(two)
    }
    await process.stop(gracePeriod: .zero)
    await old.stop(one)
    await session.hangUp()
    await nextSession.hangUp()
  }
  // @use-case:end daemon.inheritance.adopted-workers-are-observed-and-stopped#unit-tests.a-second-daemon-observes-or-stops-a-real-inherited-sleep
}

private extension AdoptedWorkersAreObservedAndStoppedTests {
  func makeLaunchers(
    _ stage: DaemonStage,
    stop: Bool,
    release: URL,
  ) -> MockOrphaningLaunchers {
    let script = stop ? nil : "while [ ! -f \(shellLiteral(release.path)) ]; do sleep 0.01; done"
    return MockOrphaningLaunchers(records: stage.records, output: stage.output, script: script)
  }

  func expectLiveAdoption(
    _ successor: DaemonRig,
    readiness: Readiness,
    process: any ProcessHandle,
  ) async {
    let held = await successor.daemon.attachments.holding(DaemonStage.id(1))
    #expect(held?.handle != nil, "adoption must create a process handle")
    #expect(await eventually(within: .seconds(30)) {
      await readiness.waitingCount == 1
    }, "adoption must register its process-exit observation")
    #expect(kill(process.pid, 0) == 0, "adoption must observe a live process")
  }

  func shellLiteral(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
  }

  func childPID(_ process: any ProcessHandle) async -> Int32? {
    for await event in process.events {
      if case let .output(.stdout, bytes) = event {
        return Int32(String(decoding: bytes, as: UTF8.self)
          .trimmingCharacters(in: .whitespacesAndNewlines))
      }
    }
    return nil
  }
}
