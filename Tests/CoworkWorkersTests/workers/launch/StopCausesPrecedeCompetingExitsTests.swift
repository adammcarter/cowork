import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.launch.stop-causes-precede-competing-exits", .timeLimit(.minutes(1)))
struct StopCausesPrecedeCompetingExitsTests {
  // @use-case:workers.launch.stop-causes-precede-competing-exits#unit-tests.stop-reserves-its-cause-before-the-induced-event-is-handled
  @Test(arguments: [
    false,
    true,
  ], [
    ProcessEvent.exited(0),
    .signalled(SIGTERM),
  ])
  func `stop reserves its cause before the induced event is handled`(
    timeout: Bool,
    event: ProcessEvent,
  ) async throws {
    let store = MockHeldStorage()
    let id = RecordStage.mint()
    try await store.create(RecordStage.record(id))
    let process = MockCompetingStopHandle(ending: event)
    let clock = ManualClock()
    let watcher = MockSettlementProbe()
    let parked = Tally()
    let settler = Settler(
      id: id,
      records: store,
      output: store,
      files: MemoryLaunchFiles(),
      watching: watcher,
      waiterParked: { parked.add("parked") },
    )
    let run = Run(id: id, handle: process, settler: settler, output: store)
    await run.follow(timeout: timeout ? .seconds(5) : nil, clock: clock)
    let stopping = Task {
      if timeout {
        await clock.advance(by: .seconds(5), onceParked: 1)
      } else {
        await run.cancel()
      }
    }
    try #require(await process.until { $0.stopping })
    #expect(await store.records.read(id)?.ending?.state == (timeout ? .timedOut : .cancelled))
    #expect(await store.records.read(id)?.completion == nil)
    let cancelled = Observed<Bool>()
    let settled = Observed<Bool>()
    let second = Task {
      await run.cancel()
      await cancelled.put(true)
    }
    let waiting = Task {
      _ = try await run.settled()
      await settled.put(true)
    }
    // The waiter parking is the last thing a correct run does while the
    // group is still stopping; a second cancel that did not join would
    // already have answered by then, or race it.
    let answeredEarly = await finishesFirst {
      await cancelled.until { $0.value != nil }
    } before: {
      await parked.reach("parked", 1)
    }
    #expect(!answeredEarly, "a second cancel joins the stop already in flight")
    #expect(await settled.value == nil, "settled must wait for process-group cleanup")
    #expect(await watcher.endings.isEmpty, "watchers cannot certify a still-stopping group")
    await process.release()
    await stopping.value
    await second.value
    try await waiting.value
    #expect(try await run.settled().state == (timeout ? .timedOut : .cancelled))
  }
  // @use-case:end workers.launch.stop-causes-precede-competing-exits#unit-tests.stop-reserves-its-cause-before-the-induced-event-is-handled
}
