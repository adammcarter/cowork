import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.launch.stop-causes-precede-competing-exits")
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
    let id = WaitStage.mint()
    try await store.create(WaitStage.record(id))
    let process = MockCompetingStopHandle(ending: event)
    let clock = ManualClock()
    let watcher = MockSettlementProbe()
    let settler = Settler(
      id: id,
      records: store,
      output: store,
      files: MemoryLaunchFiles(),
      watching: watcher,
    )
    let run = Run(id: id, handle: process, settler: settler, output: store)
    await run.follow(timeout: timeout ? .seconds(5) : nil, clock: clock)
    let stopping = Task {
      if timeout {
        #expect(await eventually { clock.sleeping == 1 })
        clock.advance(by: .seconds(5))
      } else {
        await run.cancel()
      }
    }
    #expect(await eventually { await process.stopping })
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
    try await Task.sleep(for: .milliseconds(100))
    #expect(await cancelled.value == nil, "a second cancel joins the stop already in flight")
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
