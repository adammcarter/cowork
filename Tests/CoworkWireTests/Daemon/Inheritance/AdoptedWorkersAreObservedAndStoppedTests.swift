//: @use-case:daemon.inheritance.adopted_workers_are_observed_and_stopped
import CoworkRecords
import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkWire

@Suite("daemon.inheritance.adopted_workers_are_observed_and_stopped")
struct AdoptedWorkersAreObservedAndStoppedTests {
  @Test func `session cancellation escalates to the inherited process group`() async throws {
    let stage = try DaemonStage()
    let launches = OrphaningLaunchers(
      records: stage.records,
      output: stage.output,
      script: "trap '' TERM; /bin/sleep 600 & echo $!; wait",
    )
    let old = DaemonRig(stage: stage, launchers: launches)
    let (one, _) = old.start()
    let session = await old.attach()
    #expect(await eventually { await session.greeting != nil })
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
    #expect(await eventually { await next.greeting != nil })
    await next.ask(.cancel(DaemonStage.id(1)))
    #expect(await eventually { await successor.daemon.attachments.liveCount == 0 })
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

  @Test func `a pid already gone at adoption gets an honest ending`() async throws {
    let stage = try DaemonStage()
    let launches = OrphaningLaunchers(records: stage.records, output: stage.output)
    let old = DaemonRig(stage: stage, launchers: launches)
    let (one, _) = old.start()
    let session = await old.attach()
    #expect(await eventually { await session.greeting != nil })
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
    #expect(await eventually { await next.greeting != nil })
    #expect(await eventually { await (try? stage.records.read(DaemonStage.id(1)))?.ending != nil })
    let ending = try #require(try await stage.records.read(DaemonStage.id(1))?.ending)
    #expect(ending.state == .orphaned)
    #expect(ending.exitStatus == nil)
    #expect(ending.reason?.contains("status unavailable") == true)
    await successor.stop(two)
    await old.stop(one)
    await session.hangUp()
    await next.hangUp()
  }

  @Test(arguments: [false, true])
  func `a second daemon observes or stops a real inherited sleep`(stop: Bool) async throws {
    let stage = try DaemonStage()
    let launches = OrphaningLaunchers(records: stage.records, output: stage.output)
    let old = DaemonRig(stage: stage, launchers: launches)
    let (one, _) = old.start()
    let session = await old.attach()
    #expect(await eventually { await session.greeting != nil })
    await session.ask(.start(
      stage.request(1, task: stop ? "600" : "0.4", workspace: stage.root.url.path()),
      row: "c",
    ))
    #expect(await eventually { await launches.handles.count == 1 })
    let process = try #require(await launches.processes.first)
    #expect(kill(process.pid, 0) == 0)
    // The predecessor's settlement path remains disconnected. Only its locks
    // disappear, as they would when its process dies.
    await stage.lock.abandonAll()
    let successor = DaemonRig(stage: stage)
    let (two, _) = successor.start()
    let nextSession = await successor.attach()
    #expect(await eventually { await nextSession.greeting != nil })
    let held = await successor.daemon.attachments.holding(DaemonStage.id(1))
    #expect(held?.handle != nil, "adoption must create a process handle")
    if stop {
      await successor.stop(two)
      #expect(
        await eventually(within: .milliseconds(300)) { kill(process.pid, 0) != 0 },
        "successor stop must end the real pid",
      )
    } else {
      #expect(await eventually(within: .seconds(2)) {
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
}

private extension AdoptedWorkersAreObservedAndStoppedTests {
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

//: @use-case:end daemon.inheritance.adopted_workers_are_observed_and_stopped
