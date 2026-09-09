//: @use-case:records.model.running_is_the_only_state_with_a_future
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

/// Running is the only state with a future.
@Suite("records.model.running_is_the_only_state_with_a_future")
struct RunningIsTheOnlyStateWithAFutureTests {
  @Test func `the three states before an ending are the ones with a future`() {
    let open: Set<DispatchState> = [.queued, .launching, .running]
    for state in DispatchState.allCases {
      #expect(state.isEnding == !open.contains(state), "\(state)")
    }
  }

  @Test(arguments: DispatchState.allCases.filter(\.isEnding))
  func `running may become any ending`(ending: DispatchState) {
    #expect(DispatchState.running.mayBecome(ending))
  }

  @Test(arguments: DispatchState.allCases.filter(\.isEnding), DispatchState.allCases)
  func `an ending may become nothing`(from: DispatchState, to: DispatchState) {
    #expect(!from.mayBecome(to))
  }

  @Test func `running may not become running`() {
    #expect(!DispatchState.running.mayBecome(.running))
  }

  @Test func `states are spelled in lower snake case on disk`() {
    #expect(DispatchState.timedOut.rawValue == "timed_out")
    for state in DispatchState.allCases {
      #expect(state.rawValue == state.rawValue.lowercased())
    }
  }

  @Test func `outcome finality is separate from completion`() {
    var record = WaitStage.record(WaitStage.mint())
    record.ending = Ending(state: .cancelled, at: Date())
    #expect(record.state == .cancelled)
    #expect(record.completion == nil)
    record.completion = Completion(at: Date(), processObserved: true)
    #expect(record.state == .cancelled)
    #expect(record.completion != nil)
  }
}

//: @use-case:end records.model.running_is_the_only_state_with_a_future
