import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport

@Suite(
  "records.store.completion-requires-an-ending-and-is-written-once",
  .timeLimit(.minutes(1)),
)
struct CompletionRequiresAnEndingAndIsWrittenOnceTests {
  // @use-case:records.store.completion-requires-an-ending-and-is-written-once#unit-tests.contract
  @Test(arguments: [false, true])
  func contract(onDisk: Bool) async throws {
    let root = try TemporaryRoot()
    let store: any RecordStoring = onDisk ? FileRecordStore(root: root.url) : MemoryRecordStore()
    let record = RecordStage.record(RecordStage.mint())
    let completion = Completion(at: Date(), processObserved: true)
    await #expect(throws: RecordStoreFailure.notFound(record.id)) {
      try await store.complete(record.id, with: completion)
    }
    try await store.create(record)
    await #expect(throws: RecordStoreFailure.stillRunning(record.id)) {
      try await store.complete(record.id, with: completion)
    }
    let ending = Ending(state: .cancelled, at: Date())
    try await store.end(record.id, with: ending)
    #expect(try await store.running().isEmpty)
    #expect(try await store.uncompleted().map(\.id) == [record.id])
    #expect(try await store.read(record.id)?.completion == nil)
    try await store.complete(record.id, with: completion)
    await #expect(throws: RecordStoreFailure.alreadyCompleted(record.id)) {
      try await store.complete(record.id, with: Completion(at: Date(), processObserved: false))
    }
    #expect(try await store.read(record.id)?.completion == completion)
    #expect(try await store.read(record.id)?.ending == ending)
    #expect(try await store.uncompleted().isEmpty)
  }

  // @use-case:end records.store.completion-requires-an-ending-and-is-written-once#unit-tests.contract

  // @use-case:records.store.completion-requires-an-ending-and-is-written-once#unit-tests.independent-stores-keep-completion-and-continuation
  @Test func `independent stores keep completion and continuation`() async throws {
    let root = try TemporaryRoot()
    let clock = ManualClock()
    let first: any RecordStoring = FileRecordStore(root: root.url, clock: clock)
    let second: any RecordStoring = FileRecordStore(root: root.url, clock: clock)
    let record = RecordStage.record(RecordStage.mint())
    try await first.create(record)
    try await first.end(record.id, with: Ending(state: .succeeded, at: Date()))
    let completion = Completion(at: Date(), processObserved: true)

    // Whichever store loses the lock retries on the shared dial, which turns
    // only while it is parked there.
    let both = Task {
      async let completed: Void = first.complete(record.id, with: completion)
      async let continued: Void = second.continueWith("next", for: record.id)
      _ = try await (completed, continued)
    }
    #expect(await ticking(clock, by: .milliseconds(2)) {
      _ = await both.result
      return !Task.isCancelled
    })
    try await both.value
    #expect(try await second.read(record.id)?.completion == completion)
    #expect(try await first.read(record.id)?.continuation == "next")
  }
  // @use-case:end records.store.completion-requires-an-ending-and-is-written-once#unit-tests.independent-stores-keep-completion-and-continuation
}
