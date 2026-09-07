//: @use-case:workers.launch.settlement_failures_are_faults
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.launch.settlement_failures_are_faults")
struct SettlementFailuresAreFaultsTests {
  @Test(arguments: [false, true])
  func `a failed ending or seal never publishes successful settlement`(seal: Bool) async throws {
    let store = HeldStorage()
    let watcher = SettlementProbe()
    let id = WaitStage.mint()
    try await store.create(WaitStage.record(id))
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

//: @use-case:end workers.launch.settlement_failures_are_faults
