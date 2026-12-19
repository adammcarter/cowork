import CoworkContract
import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport

@Suite("registry.ledger.summary-separates-outcome-from-completion")
struct SummarySeparatesOutcomeFromCompletionTests {
  // @use-case:registry.ledger.summary-separates-outcome-from-completion#unit-tests.state-and-settlement-counts
  @Test func `state and settlement counts`() async throws {
    let store = MemoryRecordStore()
    for (index, state) in DispatchState.allCases.enumerated() {
      let id = RecordStage.mint(seed: UInt64(index + 1))
      var record = Self.record(id, in: state)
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
    await store.refuseInventory([.unreadable(RecordStage.mint(seed: 99), "corrupt")])
    let summary = try await ledger(records: store).snapshot().summary
    #expect(summary.total == 11)
    #expect(summary.running == 3, "queued, launching and running are all still open")
    #expect(summary.ended == 8)
    #expect(summary.completed == 4)
    #expect(summary.uncompleted == 7)
    #expect(summary.settlementFaults == 4)
    #expect(summary.unknown == 1)
    for state in DispatchState.allCases {
      #expect(summary.states[state] == 1)
    }
  }

  // @use-case:end registry.ledger.summary-separates-outcome-from-completion#unit-tests.state-and-settlement-counts

  // @use-case:registry.ledger.summary-separates-outcome-from-completion#unit-tests.zero-and-one
  @Test func `zero and one`() async throws {
    let store = MemoryRecordStore()
    let reader = ledger(records: store)
    let zero = try await reader.snapshot().summary
    #expect(zero.total == 0)
    #expect(zero.unknown == 0)
    for state in DispatchState.allCases {
      #expect(zero.states[state] == 0)
    }
    try await store.create(RecordStage.record(RecordStage.mint()))
    #expect(try await reader.snapshot().summary.total == 1)
  }

  // @use-case:end registry.ledger.summary-separates-outcome-from-completion#unit-tests.zero-and-one

  // @use-case:registry.ledger.summary-separates-outcome-from-completion#unit-tests.mixed-state-conservation
  @Test(.soak) func `mixed state conservation`() async throws {
    let store = MemoryRecordStore()
    let states = DispatchState.allCases
    for seed in 0 ..< 1400 {
      let state = states[seed % states.count]
      var record = Self.record(RecordStage.mint(seed: UInt64(seed + 1)), in: state)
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
    #expect(summary.running == 384, "the three open states")
    #expect(summary.ended == 1016)
    #expect(summary.completed == 508)
    #expect(summary.uncompleted == 892)
    let expected: [DispatchState: Int] = [
      .queued: 128,
      .launching: 128,
      .running: 128,
      .succeeded: 127,
      .failed: 127,
      .needsInput: 127,
      .blocked: 127,
      .cancelled: 127,
      .timedOut: 127,
      .orphaned: 127,
      .lost: 127,
    ]
    #expect(summary.states == expected)
  }
  // @use-case:end registry.ledger.summary-separates-outcome-from-completion#unit-tests.mixed-state-conservation
}

private extension SummarySeparatesOutcomeFromCompletionTests {
  /// A record that genuinely reads back in `state`: the open states are told
  /// apart by launch evidence, not by a field anybody writes.
  static func record(_ id: DispatchID, in state: DispatchState) -> Record {
    var record = RecordStage.record(id)
    switch state {
    case .queued: break
    case .launching: record.launchAuthorisedAt = Date(timeIntervalSince1970: 1)
    default: record.pid = 4242
    }
    return record
  }
}
