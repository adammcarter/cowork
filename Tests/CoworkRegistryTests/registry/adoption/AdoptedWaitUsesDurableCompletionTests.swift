import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("registry.adoption.adopted-wait-uses-durable-completion")
struct AdoptedWaitUsesDurableCompletionTests {
  // @use-case:registry.adoption.adopted-wait-uses-durable-completion#unit-tests.completion-releases-waiters
  @Test(arguments: [
    1,
    8,
  ]) func `completion releases waiters`(count: Int) async throws {
    try await proveWaiters(count)
  }

  // @use-case:end registry.adoption.adopted-wait-uses-durable-completion#unit-tests.completion-releases-waiters

  // @use-case:registry.adoption.adopted-wait-uses-durable-completion#unit-tests.cancelling-caller-leaves-dispatch-alone
  @Test func `cancelling caller leaves dispatch alone`() async throws {
    let stage = WaitStage()
    let id = await stage.started()
    let view = try await ledger(records: stage.records).adoption(session: "s_1", resuming: [id])
    #expect(view.ledger.records.map(\.id) == [id])
    let waiting: any Waiting = stage.waits
    let task = Task { await waiting.wait(for: id, bound: .seconds(60)) }
    #expect(await eventually { await stage.waits.parkedCount == 1 })
    task.cancel()
    #expect(await task.value == .gaveUp)
    #expect(await stage.records.read(id)?.ending == nil)
  }

  // @use-case:end registry.adoption.adopted-wait-uses-durable-completion#unit-tests.cancelling-caller-leaves-dispatch-alone

  // @use-case:registry.adoption.adopted-wait-uses-durable-completion#unit-tests.many-waiters
  @Test(.soak) func `many waiters`() async throws {
    try await proveWaiters(1000)
  }
  // @use-case:end registry.adoption.adopted-wait-uses-durable-completion#unit-tests.many-waiters
}

private extension AdoptedWaitUsesDurableCompletionTests {
  func proveWaiters(_ count: Int) async throws {
    let stage = WaitStage()
    let id = await stage.started()
    let ending = stage.ending(.lost, reason: "identity unproven")
    try await stage.records.end(id, with: ending)
    let view = try await ledger(records: stage.records).adoption(session: "s_1", resuming: [id])
    #expect(view.ledger.records.first?.ending == ending)
    let waiting: any Waiting = stage.waits
    #expect(await waiting.wait(for: id, bound: .zero) == .boundElapsed(
      after: .zero,
      waitsRunOut: 1,
    ))
    let tasks = (0 ..< count).map { _ in
      Task { await waiting.wait(for: id, bound: .seconds(60)) }
    }
    #expect(await eventually { await stage.waits.parkedCount == count })
    try await stage.records.complete(id, with: Completion(at: ending.at, processObserved: false))
    for task in tasks {
      let result = await within(.seconds(5)) { await task.value }
      #expect(result == .ended(ending))
      task.cancel()
    }
    #expect(await stage.waits.parkedCount == 0)
    let fresh: any Waiting = Waits(records: stage.records)
    #expect(await fresh.wait(for: id, bound: .zero) == .ended(ending))
  }
}
