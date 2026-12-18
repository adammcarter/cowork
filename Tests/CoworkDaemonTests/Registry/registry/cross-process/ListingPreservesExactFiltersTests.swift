import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("registry.cross-process.listing-preserves-exact-filters")
struct ListingPreservesExactFiltersTests {
  // @use-case:registry.cross-process.listing-preserves-exact-filters#unit-tests.exact-predicates
  @Test(arguments: [
    0,
    1,
    2,
    3,
    4,
    5,
  ]) func `exact predicates`(_ choice: Int) async throws {
    let stage = try DaemonStage()
    let rig = DaemonRig(stage: stage)
    let (task, _) = rig.start()
    let session = await rig.attach()
    #expect(await eventually { await session.greeting != nil })
    let records = [
      Record(
        id: DaemonStage.id(1),
        backend: "",
        intent: "one",
        origin: Origin(session: ""),
        startedAt: Date(),
        tags: ["é"],
      ),
      Record(
        id: DaemonStage.id(2),
        backend: "c",
        intent: "two",
        origin: Origin(session: "s"),
        startedAt: Date(),
        tags: ["e\u{301}"],
        // A listed dispatch is one a worker was handed; without a registered
        // spawn it reads queued and the running filter would not name it.
        pid: 4242,
      ),
    ]
    for record in records {
      try await stage.records.create(record)
    }
    let filters = filters(for: records)
    let expected = [[
      1,
      2,
    ], [1], [2], [], [2], []][choice].map(DaemonStage.id)
    await session.ask(.list(
      request: "r",
      filter: filters[choice],
      token: nil,
      offset: nil,
      limit: 10,
    ))
    if case let .listed(_, actual, next, refusals) = await session.answer(for: "r")?.result {
      #expect(actual.map(\.id) == expected)
      #expect(next == nil)
      #expect(refusals.isEmpty)
    } else {
      Issue.record("Missing filtered inventory")
    }
    await rig.stop(task)
  }

  // @use-case:end registry.cross-process.listing-preserves-exact-filters#unit-tests.exact-predicates

  // @use-case:registry.cross-process.listing-preserves-exact-filters#unit-tests.many-readers-during-unrelated-settlement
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
          await session.ask(.list(
            request: "r",
            filter: LedgerFilter(backend: "c", tag: "shared"),
            token: nil,
            offset: nil,
            limit: 1000,
          ))
          if case let .listed(_, records, _, refusals) = await session.answer(for: "r")?.result {
            #expect(records.count == 200)
            #expect(records.allSatisfy { $0.backend == "c" && ($0.tags ?? []).contains("shared") })
            #expect(refusals.isEmpty)
          } else {
            Issue.record("Filtered inventory lost membership under writes")
          }
          await session.hangUp()
        }
      }
    }
    await rig.stop(task)
  }

  // @use-case:end registry.cross-process.listing-preserves-exact-filters#unit-tests.many-readers-during-unrelated-settlement

  // @use-case:registry.cross-process.listing-preserves-exact-filters#unit-tests.named-inventory-damage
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
    await session.ask(.list(
      request: "r",
      filter: LedgerFilter(tag: "absent"),
      token: nil,
      offset: nil,
      limit: 1,
    ))
    let result = await session.answer(for: "r")?.result
    if inaccessible {
      if case let .refused(.storage(actual)) = result {
        #expect(actual == failure)
      } else {
        Issue.record("Root refusal became an empty success")
      }
    } else {
      if case let .listed(_, records, _, refusals) = result {
        #expect(records.isEmpty)
        #expect(refusals == [failure])
      } else {
        Issue.record("Unknown membership was dropped")
      }
    }
    await store.failInventory(nil)
    await rig.stop(task)
  }
  // @use-case:end registry.cross-process.listing-preserves-exact-filters#unit-tests.named-inventory-damage
}

private extension ListingPreservesExactFiltersTests {
  func filters(for records: [Record]) -> [LedgerFilter] {
    [
      LedgerFilter(),
      LedgerFilter(backend: "", session: "", tag: "é"),
      LedgerFilter(tag: "e\u{301}"),
      LedgerFilter(state: .lost),
      LedgerFilter(id: records[1].id, state: .running, backend: "c", session: "s"),
      LedgerFilter(id: records[0].id, backend: "c"),
    ]
  }
}
