import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("registry.cross-process.status-preserves-durable-facts", .timeLimit(.minutes(1)))
struct StatusPreservesDurableFactsTests {
  // @use-case:registry.cross-process.status-preserves-durable-facts#unit-tests.durable-states
  @Test(arguments: [
    0,
    1,
    2,
    3,
    4,
  ]) func `durable states`(_ state: Int) async throws {
    let stage = try DaemonStage()
    let rig = DaemonRig(stage: stage)
    let (task, _) = rig.start()
    let session = await rig.attach()
    await session.greeted()
    var record = RecordStage.record(DaemonStage.id(state))
    if state > 0 {
      record.ending = Ending(state: state == 3 ? .lost : .succeeded, at: Date())
    }
    if state == 2 || state ==
      3
    {
      record.completion = Completion(at: Date(), processObserved: true)
    }
    if state == 4 {
      record.settlementFault = "could not seal"
    }
    try await stage.records.create(record)
    await session.ask(.status(request: "r", id: record.id.value))
    let answer = await session.answer(for: "r")
    if case let .status(actual) = answer?.result {
      #expect(actual == record)
    } else {
      Issue.record("Missing persisted status")
    }
    await rig.stop(task)
  }

  // @use-case:end registry.cross-process.status-preserves-durable-facts#unit-tests.durable-states

  // @use-case:registry.cross-process.status-preserves-durable-facts#unit-tests.damaged-is-not-absent
  @Test func `damaged is not absent`() async throws {
    let stage = try DaemonStage()
    let rig = DaemonRig(stage: stage, records: MockReadRefusingRecords(stage.records))
    let (task, _) = rig.start()
    let session = await rig.attach()
    let id = DaemonStage.id(1)
    await session.ask(.status(request: "r", id: id.value))
    if case let .failed(said) = await session.answer(for: "r")?.result {
      #expect(said == LedgerFailure.storage(.unreadable(id, "read refused")).said)
    } else {
      Issue.record("Storage failure became absence")
    }
    await rig.stop(task)
  }

  // @use-case:end registry.cross-process.status-preserves-durable-facts#unit-tests.damaged-is-not-absent

  // @use-case:registry.cross-process.status-preserves-durable-facts#unit-tests.concurrent-readers
  @Test(.soak) func `concurrent readers`() async throws {
    let stage = try DaemonStage()
    let rig = DaemonRig(stage: stage)
    let (task, _) = rig.start()
    let ready = await rig.attach()
    await ready.greeted()
    var record = RecordStage.record(DaemonStage.id(1))
    record.ending = Ending(state: .succeeded, at: Date())
    record.completion = Completion(at: Date(), processObserved: true)
    try await stage.records.create(record)
    let expected = record
    await withTaskGroup(of: Void.self) { group in
      for _ in 0 ..< 100 {
        group.addTask {
          let session = await rig.attach()
          await session.ask(.status(request: "r", id: expected.id.value))
          if case let .status(actual) = await session.answer(for: "r")?
            .result
          {
            #expect(actual == expected)
          } else {
            Issue.record("Concurrent reader lost durable facts")
          }
          await session.hangUp()
        }
      }
    }
    await rig.stop(task)
  }

  // @use-case:end registry.cross-process.status-preserves-durable-facts#unit-tests.concurrent-readers

  // @use-case:registry.cross-process.status-preserves-durable-facts#unit-tests.named-absence
  @Test(arguments: [
    "",
    "bad",
    DaemonStage.id(99).value,
  ]) func `named absence`(_ id: String) async throws {
    let stage = try DaemonStage()
    let rig = DaemonRig(stage: stage)
    let (task, _) = rig.start()
    let session = await rig.attach()
    await session.ask(.status(request: "r", id: id))
    let answer = await session.answer(for: "r")
    if case let .failed(said) = answer?.result {
      #expect(said == (DispatchID(id).map { LedgerFailure.notFound($0) } ?? .invalidID).said)
    } else {
      Issue.record("Missing named refusal")
    }
    await rig.stop(task)
  }
  // @use-case:end registry.cross-process.status-preserves-durable-facts#unit-tests.named-absence
}
