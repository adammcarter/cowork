//: @use-case:workers.launch.stop_causes_precede_competing_exits
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.launch.stop_causes_precede_competing_exits")
struct StopCausesPrecedeCompetingExitsTests {
  @Test(arguments: [false, true], [ProcessEvent.exited(0), .signalled(SIGTERM)])
  func `stop reserves its cause before the induced event is handled`(
    timeout: Bool,
    event: ProcessEvent,
  ) async throws {
    let store = HeldStorage()
    let id = WaitStage.mint()
    try await store.create(WaitStage.record(id))
    let process = CompetingStopHandle(ending: event)
    let clock = ManualClock()
    let settler = Settler(id: id, records: store, output: store, files: MemoryLaunchFiles())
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
    #expect(await eventually { await store.records.read(id)?.ending != nil })
    #expect(await store.records.read(id)?.ending?.state == (timeout ? .timedOut : .cancelled))
    await process.release()
    await stopping.value
    #expect(try await run.settled().state == (timeout ? .timedOut : .cancelled))
  }
}

//: @use-case:end workers.launch.stop_causes_precede_competing_exits
