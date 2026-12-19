import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.launch.settlement-failures-are-faults", .timeLimit(.minutes(1)))
struct SettlementFailuresAreFaultsTests {
  // @use-case:workers.launch.settlement-failures-are-faults#unit-tests.append-failures-reach-every-settlement-observer
  @Test(arguments: [
    "unwritable",
    "unreadable",
    "sealed",
  ])
  func `append failures reach every settlement observer`(kind: String) async throws {
    let store = MockHeldStorage()
    let watcher = MockSettlementProbe()
    let id = RecordStage.mint()
    try await store.create(RecordStage.record(id))
    let fault: OutputStoreFailure = kind == "sealed" ? .alreadySealed(id) :
      kind == "unreadable" ? .unreadable(id, "corrupt ledger") : .unwritable(id, "append refused")
    await store.fail(append: fault)
    let process = try await MockSpawner(fallback: .init(stdout: Data("lost".utf8)))
      .spawn(ProcessSpec(executable: "/bin/fake", arguments: [], environment: [:]))
    let run = Run(
      id: id,
      handle: process,
      settler: Settler(
        id: id,
        records: store,
        output: store,
        files: MemoryLaunchFiles(),
        watching: watcher,
      ),
      output: store,
    )
    await run.follow(timeout: nil, clock: ManualClock())
    for _ in 0 ..< 2 {
      await #expect(throws: SettlementFault.output(fault)) { try await run.settled() }
    }
    try #require(await watcher.until { !$0.faults.isEmpty })
    #expect(await watcher.faults == [.output(fault)])
    #expect(await watcher.endings.isEmpty)
    #expect(await store.sealCalls == 0)
    #expect(await store.records.read(id)?.ending != nil)
  }

  // @use-case:end workers.launch.settlement-failures-are-faults#unit-tests.append-failures-reach-every-settlement-observer

  // @use-case:workers.launch.settlement-failures-are-faults#unit-tests.a-failed-ending-or-seal-never-publishes-successful-settlement
  @Test(arguments: [
    false,
    true,
  ])
  func `a failed ending or seal never publishes successful settlement`(seal: Bool) async throws {
    let store = MockHeldStorage()
    let watcher = MockSettlementProbe()
    let id = RecordStage.mint()
    try await store.create(RecordStage.record(id))
    await store.fail(ending: !seal, seal: seal)
    let settler = Settler(
      id: id,
      records: store,
      output: store,
      files: MemoryLaunchFiles(),
      watching: watcher,
    )
    let ending = Ending(state: .succeeded, at: Date(), exitStatus: 0)
    let early = Task { await result { try await settler.settled() } }
    await settler.settle(ending)
    let first = await early.value
    let later = await result { try await settler.settled() }
    #expect(isFault(first), "storage failure must surface as a settlement fault")
    #expect(isFault(later), "late waiters must receive the same fault")
    #expect(await watcher.endings.isEmpty, "no success notification on storage failure")
    let expected: SettlementFault = seal ? .output(.unwritable(id, "seal refused")) :
      .ending(.unwritable(
        id,
        "disk full",
      ))
    #expect(await watcher.faults == [expected])
    if case let .failure(error) = first {
      #expect(error as? SettlementFault == expected)
    }
    if case let .failure(error) = later {
      #expect(error as? SettlementFault == expected)
    }
    #expect(await store.records.read(id)?.ending == (seal ? ending : nil))
    #expect(await store.output.read(.stdout, of: id).sealed == false)
  }
  // @use-case:end workers.launch.settlement-failures-are-faults#unit-tests.a-failed-ending-or-seal-never-publishes-successful-settlement
}

private extension SettlementFailuresAreFaultsTests {
  func result(_ body: @Sendable () async throws -> Ending) async -> Result<Ending, any Error> {
    do { return try await .success(body()) } catch { return .failure(error) }
  }

  func isFault(_ result: Result<Ending, any Error>) -> Bool {
    if case .failure = result {
      return true
    }
    return false
  }
}
