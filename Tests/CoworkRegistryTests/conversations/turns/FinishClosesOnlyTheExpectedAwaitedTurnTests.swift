import CoworkContract
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.turns.finish-closes-only-the-expected-awaited-turn")
struct FinishClosesOnlyTheExpectedAwaitedTurnTests {
  // @use-case:conversations.turns.finish-closes-only-the-expected-awaited-turn#unit-tests.guarded-eof
  @Test func `guarded EOF`() async throws {
    let stage = DispatchStage()
    let id = await stage.started()
    let service = conversations(records: stage.records)
    let input = MemoryConversationInput()
    await service.attach(input, to: id)
    _ = try await service.perform(.begin, for: id)
    await #expect(throws: ConversationFailure.notAwaiting) {
      try await service.perform(.finish(expected: 1), for: id)
    }
    _ = try await service.perform(.awaitTurn(1), for: id)
    await #expect(throws: ConversationFailure.wrongTurn) {
      try await service.perform(.finish(expected: 2), for: id)
    }
    _ = try await service.perform(.finish(expected: 1), for: id)
    #expect(await input.closes == 1)
    #expect(await stage.records.read(id)?.ending == nil)
    #expect(await stage.records.read(id)?.completion == nil)
    await #expect(throws: ConversationFailure.notAwaiting) {
      try await service.perform(.finish(expected: 1), for: id)
    }
  }

  // @use-case:end conversations.turns.finish-closes-only-the-expected-awaited-turn#unit-tests.guarded-eof

  // @use-case:conversations.turns.finish-closes-only-the-expected-awaited-turn#unit-tests.finish-races-reply
  @Test func `finish races reply`() async throws {
    let stage = DispatchStage()
    let id = await stage.started()
    let service = conversations(records: stage.records)
    let input = MemoryConversationInput()
    await service.attach(input, to: id)
    _ = try await service.perform(.begin, for: id)
    _ = try await service.perform(.awaitTurn(1), for: id)
    let wins = await withTaskGroup(of: Bool.self) { group in
      group.addTask { await (try? service.perform(.finish(expected: 1), for: id)) != nil }
      group
        .addTask { await (try? service.perform(.reply(expected: 1, text: "next"), for: id)) != nil }
      var count = 0
      for await won in group where won {
        count += 1
      }
      return count
    }
    #expect(wins == 1)
    #expect(await stage.records.read(id)?.ending == nil)
  }
  // @use-case:end conversations.turns.finish-closes-only-the-expected-awaited-turn#unit-tests.finish-races-reply
}
