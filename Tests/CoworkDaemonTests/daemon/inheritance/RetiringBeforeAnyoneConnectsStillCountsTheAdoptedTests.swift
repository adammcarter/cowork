import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// The order is the whole of it. Adoption happens inside the window before
/// anything can retire the daemon, so a daemon asked to retire before anybody
/// connects still counts the worker it adopted. A daemon that retired out from
/// under an inherited worker would be killing work that had just survived one
/// death.
@Suite(
  "daemon.inheritance.retiring-before-anyone-connects-still-counts-the-adopted",
  .timeLimit(.minutes(1)),
)
struct RetiringBeforeAnyoneConnectsStillCountsTheAdoptedTests {
  // @use-case:daemon.inheritance.retiring-before-anyone-connects-still-counts-the-adopted#unit-tests.a-daemon-retired-before-anybody-connects-waits-for-what-it-adopted
  @Test func `a daemon retired before anybody connects waits for what it adopted`() async throws {
    let processes = MockProcessTable()
    let stage = try DaemonStage(processes: processes)
    let inherited = try await MockInheritedWorkers(
      [stage.leftRunning(1)],
      records: stage.records,
      processes: processes,
    )
    let (running, departed) = stage.startWatched()
    await stage.journal.reached("accept")
    #expect(await stage.daemon.attachments.liveCount == 1)

    await stage.daemon.attachments.retire(because: "a newer cowork is installed")
    // Hours of ticks, with nothing else touching the daemon at all.
    #expect(await turnsQuietly(stage.clock, by: .seconds(3600), laps: 24, parked: 1) {
      await departed.until { $0.hasGone }
    })

    #expect(await departed.hasGone == false, "it still owes the adopted worker an ending")

    inherited.stop()
    #expect(await ticking(stage.clock, by: .seconds(60)) {
      await departed.until { $0.hasGone }
    })
    #expect(await running.value == .retired("a newer cowork is installed"))
    #expect(try await stage.records.read(DaemonStage.id(1))?.completion != nil)
  }

  // @use-case:end daemon.inheritance.retiring-before-anyone-connects-still-counts-the-adopted#unit-tests.a-daemon-retired-before-anybody-connects-waits-for-what-it-adopted

  // @use-case:daemon.inheritance.retiring-before-anyone-connects-still-counts-the-adopted#unit-tests.retiring-with-nothing-adopted-leaves-at-once
  @Test func `retiring with nothing adopted leaves at once`() async throws {
    let stage = try DaemonStage()
    let (running, departed) = stage.startWatched()
    await stage.journal.reached("accept")

    await stage.daemon.attachments.retire(because: "nothing to finish")
    #expect(await ticking(stage.clock, by: .seconds(60)) {
      await departed.until { $0.hasGone }
    })

    #expect(await running.value == .retired("nothing to finish"))
  }

  // @use-case:end daemon.inheritance.retiring-before-anyone-connects-still-counts-the-adopted#unit-tests.retiring-with-nothing-adopted-leaves-at-once

  // @use-case:daemon.inheritance.retiring-before-anyone-connects-still-counts-the-adopted#unit-tests.retirement-is-decided-once-and-never-taken-back
  @Test func `retirement is decided once and never taken back`() async throws {
    let processes = MockProcessTable()
    let stage = try DaemonStage(processes: processes)
    _ = try await MockInheritedWorkers(
      [stage.leftRunning(1)],
      records: stage.records,
      processes: processes,
    )
    let running = stage.start()
    await stage.journal.reached("accept")
    #expect(await stage.daemon.attachments.liveCount == 1)

    await stage.daemon.attachments.retire(because: "the first reason")
    await stage.daemon.attachments.retire(because: "a second reason")

    #expect(await stage.daemon.attachments.retiring == "the first reason")
    await stage.stop(running)
  }
  // @use-case:end daemon.inheritance.retiring-before-anyone-connects-still-counts-the-adopted#unit-tests.retirement-is-decided-once-and-never-taken-back
}
