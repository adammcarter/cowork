import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

/// A wait is a SUSPENSION. The naive answer — a thread per waiter blocked on a
/// condition, or a poll per waiter per tick — spends the machine at a handful of
/// dispatches, and one cowork serves every session on the box. A thousand parked
/// callers are a thousand continuations and no threads at all.
@Suite("registry.waiting.waiting-costs-no-thread", .timeLimit(.minutes(1)))
struct WaitingCostsNoThreadTests {
  // @use-case:registry.waiting.waiting-costs-no-thread#unit-tests.a-thousand-parked-waiters-cost-no-threads
  @Test func `a thousand parked waiters cost no threads`() async {
    let stage = WaitStage()
    let id = await stage.started()
    let before = ThreadCount.current

    let parked = Task {
      await withTaskGroup(of: Waited.self) { group in
        for _ in 0 ..< 1000 {
          group.addTask { await stage.waits.wait(for: id, bound: .seconds(3600)) }
        }
        var answered = 0
        for await _ in group {
          answered += 1
        }
        return answered
      }
    }
    await stage.clock.parked(atLeast: 1000)
    let during = ThreadCount.current

    await stage.settle(id, stage.ending(.succeeded, exitStatus: 0))
    #expect(await parked.value == 1000, "the measurement is of parking, not of leaking")

    /// The design this refuses spends one thread PER waiter — a thousand here.
    /// Fewer than half of that is a different design; a few, from suites running
    /// alongside, is noise.
    #expect(during - before < 500, "\(during - before) threads appeared for 1000 parked waiters")
  }

  // @use-case:end registry.waiting.waiting-costs-no-thread#unit-tests.a-thousand-parked-waiters-cost-no-threads

  // @use-case:registry.waiting.waiting-costs-no-thread#unit-tests.a-parked-wait-does-no-work-until-somebody-releases-it
  @Test func `a parked wait does no work until somebody releases it`() async {
    /// Nothing polls. With the dial never turned and no settlement, a parked
    /// waiter simply stays parked: it cannot wake itself, and it cannot wake on
    /// a tick, because there is no tick.
    let stage = WaitStage()
    let id = await stage.started()
    let answer = Observed<Waited>()
    let parked = Task {
      let waited = await stage.waits.wait(for: id, bound: .seconds(3600))
      await answer.put(waited)
      return waited
    }
    await stage.clock.parked(atLeast: 1)

    // The watch beside it re-reads the ledger every 25 ms; twelve of its laps
    // are the 300 ms this once slept for real, and none of them releases it.
    await stage.rereads.parked(atLeast: 1)
    for _ in 0 ..< 12 {
      // Each lap re-reads before it sleeps again, so once the watch is back on
      // the dial that lap's read is done.
      stage.rereads.advance(by: .milliseconds(25))
      _ = await finishesFirst {
        await answer.until { $0.value != nil }
      } before: {
        await stage.rereads.parked(atLeast: 1)
      }
      #expect(
        await stage.waits.parkedCount == 1,
        "nothing but a settlement, a question, the dial or giving up releases it",
      )
    }
    #expect(await stage.waits.parkedCount == 1)
    #expect(stage.clock.sleeping == 1, "its bound is the one sleeper on the dial")

    parked.cancel()
    #expect(await parked.value == .gaveUp)
  }
  // @use-case:end registry.waiting.waiting-costs-no-thread#unit-tests.a-parked-wait-does-no-work-until-somebody-releases-it
}
