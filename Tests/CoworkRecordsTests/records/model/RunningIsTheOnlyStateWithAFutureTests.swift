import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// Running is the only state with a future.
@Suite("records.model.running-is-the-only-state-with-a-future")
struct RunningIsTheOnlyStateWithAFutureTests {
  // @use-case:records.model.running-is-the-only-state-with-a-future#unit-tests.the-three-states-before-an-ending-are-the-ones-with-a-future
  @Test func `the three states before an ending are the ones with a future`() {
    let open: Set<DispatchState> = [.queued, .launching, .running]
    for state in DispatchState.allCases {
      #expect(state.isEnding == !open.contains(state), "\(state)")
    }
  }

  // @use-case:end records.model.running-is-the-only-state-with-a-future#unit-tests.the-three-states-before-an-ending-are-the-ones-with-a-future

  // @use-case:records.model.running-is-the-only-state-with-a-future#unit-tests.running-may-become-any-ending
  @Test(arguments: DispatchState.allCases.filter(\.isEnding))
  func `running may become any ending`(ending: DispatchState) {
    #expect(DispatchState.running.mayBecome(ending))
  }

  // @use-case:end records.model.running-is-the-only-state-with-a-future#unit-tests.running-may-become-any-ending

  // @use-case:records.model.running-is-the-only-state-with-a-future#unit-tests.an-ending-may-become-nothing
  @Test(arguments: DispatchState.allCases.filter(\.isEnding), DispatchState.allCases)
  func `an ending may become nothing`(from: DispatchState, to: DispatchState) {
    #expect(!from.mayBecome(to))
  }

  // @use-case:end records.model.running-is-the-only-state-with-a-future#unit-tests.an-ending-may-become-nothing

  // @use-case:records.model.running-is-the-only-state-with-a-future#unit-tests.running-may-not-become-running
  @Test func `running may not become running`() {
    #expect(!DispatchState.running.mayBecome(.running))
  }

  // @use-case:end records.model.running-is-the-only-state-with-a-future#unit-tests.running-may-not-become-running

  // @use-case:records.model.running-is-the-only-state-with-a-future#unit-tests.states-are-spelled-in-lower-snake-case-on-disk
  @Test func `states are spelled in lower snake case on disk`() {
    #expect(DispatchState.timedOut.rawValue == "timed_out")
    for state in DispatchState.allCases {
      #expect(state.rawValue == state.rawValue.lowercased())
    }
  }

  // @use-case:end records.model.running-is-the-only-state-with-a-future#unit-tests.states-are-spelled-in-lower-snake-case-on-disk

  // @use-case:records.model.running-is-the-only-state-with-a-future#unit-tests.outcome-finality-is-separate-from-completion
  @Test func `outcome finality is separate from completion`() {
    var record = WaitStage.record(WaitStage.mint())
    record.ending = Ending(state: .cancelled, at: Date())
    #expect(record.state == .cancelled)
    #expect(record.completion == nil)
    record.completion = Completion(at: Date(), processObserved: true)
    #expect(record.state == .cancelled)
    #expect(record.completion != nil)
  }
  // @use-case:end records.model.running-is-the-only-state-with-a-future#unit-tests.outcome-finality-is-separate-from-completion
}
