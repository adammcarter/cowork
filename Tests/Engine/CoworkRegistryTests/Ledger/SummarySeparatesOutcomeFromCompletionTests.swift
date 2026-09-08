//: @use-case:registry.ledger.summary_separates_outcome_from_completion
import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

@Suite("registry.ledger.summary_separates_outcome_from_completion")
struct SummarySeparatesOutcomeFromCompletionTests {
  @Test func `state and settlement counts`() async throws {
    let store = MemoryRecordStore()
    for (index, state) in DispatchState.allCases.enumerated() {
      let id = WaitStage.mint(seed: UInt64(index + 1))
      var record = WaitStage.record(id)
      if state.isEnding {
        record.ending = Ending(state: state, at: record.startedAt)
        if index.isMultiple(of: 2) {
          record.completion = Completion(at: record.startedAt, processObserved: false)
        } else {
          record.settlementFault = "unsealed"
        }
      }
      try await store.create(record)
    }
    await store.refuseInventory([.unreadable(WaitStage.mint(seed: 99), "corrupt")])
    let summary = try await ledger(records: store).snapshot().summary
    #expect(summary.total == 7)
    #expect(summary.running == 1)
    #expect(summary.ended == 6)
    #expect(summary.completed == 3)
    #expect(summary.uncompleted == 4)
    #expect(summary.settlementFaults == 3)
    #expect(summary.unknown == 1)
    for state in DispatchState.allCases {
      #expect(summary.states[state] == 1)
    }
  }

  @Test func `zero and one`() async throws {
    let store = MemoryRecordStore()
    let reader = ledger(records: store)
    let zero = try await reader.snapshot().summary
    #expect(zero.total == 0)
    #expect(zero.unknown == 0)
    for state in DispatchState.allCases {
      #expect(zero.states[state] == 0)
    }
    try await store.create(WaitStage.record(WaitStage.mint()))
    #expect(try await reader.snapshot().summary.total == 1)
  }

  @Test(.soak) func `mixed state conservation`() async throws {
    let store = MemoryRecordStore()
    let states = DispatchState.allCases
    for seed in 0 ..< 1400 {
      var record = WaitStage.record(WaitStage.mint(seed: UInt64(seed + 1)))
      let state = states[seed % states.count]
      if state.isEnding {
        record.ending = Ending(state: state, at: record.startedAt)
        if seed.isMultiple(of: 2) {
          record.completion = Completion(at: record.startedAt, processObserved: false)
        }
      }
      try await store.create(record)
    }
    let summary = try await ledger(records: store).snapshot().summary
    #expect(summary.total == 1400)
    #expect(summary.running == 200)
    #expect(summary.ended == 1200)
    #expect(summary.completed == 600)
    #expect(summary.uncompleted == 800)
    for state in states {
      #expect(summary.states[state] == 200)
    }
  }
}

//: @use-case:end registry.ledger.summary_separates_outcome_from_completion
