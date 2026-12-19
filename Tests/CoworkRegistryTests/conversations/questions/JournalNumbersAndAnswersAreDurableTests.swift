import CoworkContract
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite(
  "conversations.questions.journal-numbers-and-answers-are-durable",
  .timeLimit(.minutes(1)),
)
struct JournalNumbersAndAnswersAreDurableTests {
  // @use-case:conversations.questions.journal-numbers-and-answers-are-durable#unit-tests.round-trip
  @Test func `round trip`() async throws {
    let stage = DispatchStage()
    let id = await stage.started()
    let service = conversations(records: stage.records)
    let asked = try await service.perform(.ask("¿Which?\n"), for: id)
    #expect(asked.questions.last?.number == 1)
    await #expect(throws: ConversationFailure.pendingQuestion) {
      try await service.perform(.ask("again"), for: id)
    }
    await #expect(throws: ConversationFailure.wrongQuestion) {
      try await service.perform(.answer(number: 2, text: "wrong"), for: id)
    }
    let answered = try await service.perform(.answer(number: 1, text: ""), for: id)
    #expect(answered.questions.last?.answer?.isEmpty == true)
    await #expect(throws: ConversationFailure.notAsking) {
      try await service.perform(.answer(number: 1, text: "again"), for: id)
    }
    let second = try await conversations(records: stage.records).perform(.ask("next"), for: id)
    #expect(second.questions.last?.number == 2)
  }

  // @use-case:end conversations.questions.journal-numbers-and-answers-are-durable#unit-tests.round-trip

  // @use-case:conversations.questions.journal-numbers-and-answers-are-durable#unit-tests.independent-file-stores-serialize-answers
  @Test func `independent file stores serialize answers`() async throws {
    let root = try TemporaryRoot()
    let id = RecordStage.mint()
    let clock = ManualClock()
    let records = FileRecordStore(root: root.url, clock: clock)
    try await records.create(RecordStage.record(id))
    _ = try await records.converse(id, .ask("one answer"))

    // Every store that loses the lock retries on the shared dial, which turns
    // only while one of them is parked there.
    let race = Task {
      await Self.competingAnswers(id, at: root, on: clock)
    }
    #expect(await ticking(clock, by: .milliseconds(2)) {
      _ = await race.value
      return !Task.isCancelled
    })
    #expect(await race.value == 1)
    #expect(try await records.read(id)?.conversation?.questions.count == 1)
  }
  // @use-case:end conversations.questions.journal-numbers-and-answers-are-durable#unit-tests.independent-file-stores-serialize-answers
}

private extension JournalNumbersAndAnswersAreDurableTests {
  /// How many of twenty independent stores had their answer accepted when
  /// each tried at once.
  static func competingAnswers(
    _ id: DispatchID,
    at root: TemporaryRoot,
    on clock: ManualClock,
  ) async -> Int {
    await withTaskGroup(of: Bool.self) { group in
      for index in 0 ..< 20 {
        group.addTask {
          let store = FileRecordStore(root: root.url, clock: clock)
          return await (try? store.converse(id, .answer(number: 1, text: "\(index)"))) != nil
        }
      }
      var count = 0
      for await won in group where won {
        count += 1
      }
      return count
    }
  }
}
