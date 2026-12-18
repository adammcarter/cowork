import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite(
  "daemon.departure.a-stop-owns-departure-until-every-signal-finishes",
  .timeLimit(.minutes(1)),
)
struct AStopOwnsDepartureUntilEverySignalFinishesTests {
  // @use-case:daemon.departure.a-stop-owns-departure-until-every-signal-finishes#unit-tests.retirement-joins-the-stop-while-its-first-signal-is-suspended
  @Test func `retirement joins the stop while its first signal is suspended`() async throws {
    let stage = try DaemonStage()
    let cancel = Suspension()
    let launches = MockControlledLaunchers(records: stage.records, cancellation: cancel)
    let rig = DaemonRig(stage: stage, launchers: launches)
    let (task, departed) = rig.start()
    let session = await rig.attach()
    await session.greeted()
    for number in 1 ... 2 {
      await session.ask(.start(stage.request(number), row: "c"))
    }
    try #require(await launches.until { $0.handles.count == 2 })
    await rig.daemon.attachments.retire(because: "upgrade")
    await rig.signals.deliverStop()
    try #require(await stage.ended(1))
    try #require(await stage.ended(2))
    #expect(try await stage.records.running().isEmpty, "both endings precede signals")
    for handle in await launches.handles {
      #expect(await handle.cancelled == false, "the first signal is still held")
    }
    #expect(
      await turning(stage.clock, by: .seconds(1), ticks: 24, until: { await departed.hasGone })
        == false,
      "no departure with a signal outstanding",
    )
    await cancel.release()
    #expect(await task.value == .stopped)
    for handle in await launches.handles {
      #expect(await handle.cancelled)
    }
    await session.hangUp()
  }
  // @use-case:end daemon.departure.a-stop-owns-departure-until-every-signal-finishes#unit-tests.retirement-joins-the-stop-while-its-first-signal-is-suspended
}
