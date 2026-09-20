//: @use-case:daemon.inheritance.adopted_settlement_is_durable
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("daemon.inheritance.adopted_settlement_is_durable")
struct AdoptedSettlementIsDurableTests {
  @Test(arguments: [false, true])
  func `an adopted ending or seal failure is a fault for every waiter`(_ seal: Bool) async throws {
    let stage = try DaemonStage()
    let record = stage.leftRunning(1)
    let store = MockHeldStorage()
    try await store.create(record)
    await store.fail(ending: !seal, seal: seal)
    let handle: any LaunchHandle = AdoptedLaunch(
      record: record,
      pid: 999_999,
      records: store,
      output: store,
      observing: ImmediateObservation(),
    )
    let expected: SettlementFault = seal ? .output(.unwritable(record.id, "seal refused"))
      : .ending(.unwritable(record.id, "disk full"))
    for _ in 0 ..< 2 {
      await #expect(throws: expected) { try await handle.settled() }
    }
    #expect(await store.output.read(.stdout, of: record.id).sealed == false)
  }

  @Test func `an unreadable durable ending cannot be replaced in memory`() async throws {
    let stage = try DaemonStage()
    let record = stage.leftRunning(1)
    let store = MockHeldStorage()
    try await store.create(record)
    try await store.end(record.id, with: Ending(state: .cancelled, at: Date()))
    let handle: any LaunchHandle = AdoptedLaunch(
      record: record,
      pid: 999_999,
      records: MockReadRefusingRecords(store),
      output: store,
      observing: ImmediateObservation(),
    )
    await #expect(throws: SettlementFault.ending(.unreadable(record.id, "read refused"))) {
      try await handle.settled()
    }
    #expect(await store.sealCalls == 0)
  }

  @Test func `an adopted exit keeps a durable earlier ending and seals its output`() async throws {
    let stage = try DaemonStage()
    let record = stage.leftRunning(1)
    let store = MockHeldStorage()
    try await store.create(record)
    try await store.append(Data("predecessor output".utf8), to: .stdout, of: record.id)
    let ending = Ending(state: .cancelled, at: Date(), reason: "predecessor stopped")
    try await store.end(record.id, with: ending)
    let handle: any LaunchHandle = AdoptedLaunch(
      record: record,
      pid: 999_999,
      records: store,
      output: store,
      observing: ImmediateObservation(),
    )
    #expect(try await handle.settled() == ending)
    #expect(try await handle.settled() == ending)
    #expect(await store.output.read(.stdout, of: record.id).sealed)
    #expect(await store.sealCalls == 1)
  }
}

//: @use-case:end daemon.inheritance.adopted_settlement_is_durable
