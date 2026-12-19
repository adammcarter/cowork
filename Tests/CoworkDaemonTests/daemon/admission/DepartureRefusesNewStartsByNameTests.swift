import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("daemon.admission.departure-refuses-new-starts-by-name", .timeLimit(.minutes(1)))
struct DepartureRefusesNewStartsByNameTests {
  // @use-case:daemon.admission.departure-refuses-new-starts-by-name#unit-tests.an-existing-session-receives-a-named-departure-refusal
  @Test(arguments: [false, true])
  func `an existing session receives a named departure refusal`(retiring: Bool) async throws {
    let stage = try DaemonStage()
    let cancel = Suspension()
    let launches = MockControlledLaunchers(records: stage.records, cancellation: cancel)
    let rig = DaemonRig(stage: stage, launchers: launches)
    let (task, _) = rig.start()
    let session = await rig.attach()
    await session.greeted()
    await session.ask(.start(stage.request(1), row: "c"))
    try #require(await launches.until { $0.handles.count == 1 })
    if retiring {
      await rig.daemon.attachments.retire(because: "test retirement")
    } else {
      await rig.signals.deliverStop()
      // The drain writes every ending only once the stop has begun.
      await stage.journal.reached("end \(DaemonStage.id(1).value)")
    }
    await session.ask(.start(stage.request(2), row: "c"))
    try #require(await session.until { $0.greetings.count == 2 })
    if case let .refused(message, status) = await session.greeting {
      #expect(message.contains(retiring ? "retiring" : "stopping"))
      #expect(status != 0)
    } else {
      Issue.record("start must be refused by name")
    }
    #expect(await launches.handles.count == 1)
    #expect(try await stage.records.read(DaemonStage.id(2)) == nil)
    await cancel.release()
    await rig.stop(task)
    await session.hangUp()
  }
  // @use-case:end daemon.admission.departure-refuses-new-starts-by-name#unit-tests.an-existing-session-receives-a-named-departure-refusal
}
