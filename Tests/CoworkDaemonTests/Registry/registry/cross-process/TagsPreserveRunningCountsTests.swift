import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("registry.cross-process.tags-preserve-running-counts")
struct TagsPreserveRunningCountsTests {
  // @use-case:registry.cross-process.tags-preserve-running-counts#unit-tests.running-labels
  @Test(arguments: [
    0,
    1,
    10,
  ]) func `running labels`(_ count: Int) async throws {
    let stage = try DaemonStage()
    let records = MemoryRecordStore()
    let rig = DaemonRig(stage: stage, records: records)
    let (task, _) = rig.start()
    let session = await rig.attach()
    #expect(await eventually { await session.greeting != nil })
    for index in 0 ..< count {
      var record = WaitStage.record(DaemonStage.id(index))
      record.tags = [
        "",
        "é",
        "é",
        "e\u{301}",
      ]
      try await records.create(record)
    }
    var ended = WaitStage.record(DaemonStage.id(999))
    ended.tags = ["ended"]
    ended.ending = Ending(state: .succeeded, at: Date())
    try await records.create(ended)
    let damage = RecordStoreFailure.unreadable(DaemonStage.id(1000), "damaged")
    await records.refuseInventory([damage])
    await session.ask(.tags(request: "r", filter: LedgerFilter()))
    if case let .tags(tags, refusals) = await session.answer(for: "r")?.result {
      #expect(tags.map(\.value).map { Array($0.utf8) } ==
        (count == 0 ? [] : [
          "",
          "e\u{301}",
          "é",
        ]).map { Array($0.utf8) })
      #expect(tags.allSatisfy { $0.workers == count })
      #expect(refusals == [damage])
    } else {
      Issue.record("Missing running tag counts")
    }
    await rig.stop(task)
  }

  // @use-case:end registry.cross-process.tags-preserve-running-counts#unit-tests.running-labels

  // @use-case:registry.cross-process.tags-preserve-running-counts#unit-tests.many-readers-during-unrelated-settlement
  @Test(.soak) func `many readers during unrelated settlement`() async throws {
    let stage = try DaemonStage()
    let rig = DaemonRig(stage: stage)
    let (task, _) = rig.start()
    let ready = await rig.attach()
    #expect(await eventually { await ready.greeting != nil })
    for index in 0 ..< 200 {
      var record = WaitStage.record(DaemonStage.id(index))
      record.tags = [
        "shared",
        "shared",
      ]
      try await stage.records.create(record)
    }
    await withTaskGroup(of: Void.self) { group in
      group.addTask {
        for index in 200 ..< 300 {
          let id = DaemonStage.id(index)
          do {
            try await stage.records.create(WaitStage.record(id))
            try await stage.records.end(id, with: Ending(state: .succeeded, at: Date()))
            try await stage.records.complete(
              id,
              with: Completion(at: Date(), processObserved: true),
            )
          } catch { Issue.record("Settlement failed: \(error)") }
        }
      }
      for _ in 0 ..< 50 {
        group.addTask {
          let session = await rig.attach()
          await session.ask(.tags(request: "r", filter: LedgerFilter(backend: "c", tag: "shared")))
          if case let .tags(tags, refusals) = await session.answer(for: "r")?.result {
            #expect(tags == [LedgerTag(value: "shared", workers: 200)])
            #expect(refusals.isEmpty)
          } else {
            Issue.record("Running tag aggregate changed under unrelated writes")
          }
          await session.hangUp()
        }
      }
    }
    await rig.stop(task)
  }

  // @use-case:end registry.cross-process.tags-preserve-running-counts#unit-tests.many-readers-during-unrelated-settlement

  // @use-case:registry.cross-process.tags-preserve-running-counts#unit-tests.named-inventory-damage
  @Test(arguments: [
    false,
    true,
  ]) func `named inventory damage`(_ inaccessible: Bool) async throws {
    let stage = try DaemonStage()
    let store = MemoryRecordStore()
    let rig = DaemonRig(stage: stage, records: store)
    let (task, _) = rig.start()
    let session = await rig.attach()
    #expect(await eventually { await session.greeting != nil })
    let failure = RecordStoreFailure.unreadable(nil, "inventory denied")
    if inaccessible {
      await store.failInventory(failure)
    } else {
      await store.refuseInventory([failure])
    }
    await session.ask(.tags(request: "r", filter: LedgerFilter()))
    let result = await session.answer(for: "r")?.result
    if inaccessible {
      if case let .refused(.storage(actual)) = result {
        #expect(actual == failure)
      } else {
        Issue.record("Root refusal became an empty success")
      }
    } else {
      if case let .tags(records, refusals) = result {
        #expect(records.isEmpty)
        #expect(refusals == [failure])
      } else {
        Issue.record("Unknown membership was dropped")
      }
    }
    await store.failInventory(nil)
    await rig.stop(task)
  }
  // @use-case:end registry.cross-process.tags-preserve-running-counts#unit-tests.named-inventory-damage
}
