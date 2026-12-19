import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.load.concurrent-journal-claims-have-one-winner", .timeLimit(.minutes(1)))
struct ConcurrentJournalClaimsHaveOneWinnerTests {
  // @use-case:conversations.load.concurrent-journal-claims-have-one-winner#unit-tests.one-answer-wins
  @Test func `one answer wins`() async throws {
    let stage = DispatchStage()
    let id = await stage.started()
    let service = conversations(records: stage.records)
    _ = try await service.perform(.ask("one"), for: id)
    let successes = await withTaskGroup(of: Bool.self) { group in
      for index in 0 ..< 100 {
        group.addTask {
          await (try? service.perform(.answer(number: 1, text: "\(index)"), for: id)) != nil
        }
      }
      var count = 0
      for await success in group where success {
        count += 1
      }
      return count
    }
    #expect(successes == 1)
  }

  // @use-case:end conversations.load.concurrent-journal-claims-have-one-winner#unit-tests.one-answer-wins

  // @use-case:conversations.load.concurrent-journal-claims-have-one-winner#unit-tests.thousand-exchanges
  @Test(.soak) func `thousand exchanges`() async throws {
    let stage = DispatchStage()
    let service = conversations(records: stage.records)
    let count = try await withThrowingTaskGroup(of: Int.self) { group in
      for seed in 1 ... 1000 {
        group.addTask {
          let id = await stage.started(seed: UInt64(seed))
          _ = try await service.perform(.ask("\(seed)"), for: id)
          let journal = try await service.perform(.answer(number: 1, text: "answer"), for: id)
          return journal.questions.last?.answer == "answer" ? 1 : 0
        }
      }
      var total = 0
      for try await value in group {
        total += value
      }
      return total
    }
    #expect(count == 1000)
  }

  // @use-case:end conversations.load.concurrent-journal-claims-have-one-winner#unit-tests.thousand-exchanges

  // @use-case:conversations.load.concurrent-journal-claims-have-one-winner#unit-tests.many-turns-and-finishes
  @Test(.soak) func `many turns and finishes`() async throws {
    let stage = DispatchStage()
    let service = conversations(records: stage.records)
    try await withThrowingTaskGroup(of: Void.self) { group in
      for seed in 1 ... 100 {
        group.addTask {
          let id = await stage.started(seed: UInt64(seed))
          let input = MemoryConversationInput()
          await service.attach(input, to: id)
          _ = try await service.perform(.begin, for: id)
          for turn in 1 ... 10 {
            _ = try await service.perform(.awaitTurn(turn), for: id)
            _ = try await service.perform(.reply(expected: turn, text: "\(turn)"), for: id)
            #expect(await input.until { $0.frames.count == turn })
          }
          _ = try await service.perform(.awaitTurn(11), for: id)
          _ = try await service.perform(.finish(expected: 11), for: id)
          #expect(await input.closes == 1)
          #expect(await input.frames.map(\.turn) == Array(2 ... 11))
        }
      }
      try await group.waitForAll()
    }
  }
  // @use-case:end conversations.load.concurrent-journal-claims-have-one-winner#unit-tests.many-turns-and-finishes
}
