import CoworkContract
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.turns.reply-claims-one-expected-turn-before-input", .timeLimit(.minutes(1)))
struct ReplyClaimsOneExpectedTurnBeforeInputTests {
  // @use-case:conversations.turns.reply-claims-one-expected-turn-before-input#unit-tests.guarded-delivery
  @Test func `guarded delivery`() async throws {
    let stage = DispatchStage()
    let id = await stage.started()
    let service = conversations(records: stage.records)
    let input = MemoryConversationInput()
    await service.attach(input, to: id)
    _ = try await service.perform(.begin, for: id)
    await #expect(throws: ConversationFailure.notAwaiting) {
      try await service.perform(.reply(expected: 1, text: "early"), for: id)
    }
    _ = try await service.perform(.awaitTurn(1), for: id)
    await #expect(throws: ConversationFailure.wrongTurn) {
      try await service.perform(.reply(expected: 2, text: "stale"), for: id)
    }
    let admitted = try await service.perform(.reply(expected: 1, text: "雪\n\""), for: id)
    #expect(admitted.turn == 2)
    #expect(admitted.phase == .running)
    #expect(await input.until { $0.frames.count == 1 })
    let frames = await input.frames
    #expect(frames.first?.turn == 2)
    #expect(frames.first?.message == "雪\n\"")
    await #expect(throws: ConversationFailure.notAwaiting) {
      try await service.perform(.reply(expected: 2, text: "duplicate"), for: id)
    }
  }

  // @use-case:end conversations.turns.reply-claims-one-expected-turn-before-input#unit-tests.guarded-delivery

  // @use-case:conversations.turns.reply-claims-one-expected-turn-before-input#unit-tests.persistence-failure-moves-no-bytes
  @Test func `persistence failure moves no bytes`() async throws {
    let records = MockHeldStorage()
    let id = RecordStage.mint()
    try await records.create(RecordStage.record(id))
    let service = conversations(records: records)
    let input = MemoryConversationInput()
    await service.attach(input, to: id)
    _ = try await service.perform(.begin, for: id)
    _ = try await service.perform(.awaitTurn(1), for: id)
    await records.failConversation(true)
    await #expect(throws: ConversationFailure.storage(.unwritable(id, "journal refused"))) {
      try await service.perform(.reply(expected: 1, text: "must not move"), for: id)
    }
    #expect(await input.frames.isEmpty)
    #expect(try await service.view(id).journal.turn == 1)
  }

  // @use-case:end conversations.turns.reply-claims-one-expected-turn-before-input#unit-tests.persistence-failure-moves-no-bytes

  // @use-case:conversations.turns.reply-claims-one-expected-turn-before-input#unit-tests.transfer-failure-is-observable-and-durable
  @Test func `transfer failure is observable and durable`() async throws {
    let stage = DispatchStage()
    let id = await stage.started()
    let service = conversations(records: stage.records)
    let input = MemoryConversationInput()
    await input.fail(.failed)
    await service.attach(input, to: id)
    _ = try await service.perform(.begin, for: id)
    _ = try await service.perform(.awaitTurn(1), for: id)
    _ = try await service.perform(.reply(expected: 1, text: "broken pipe"), for: id)
    // The failure is noted in memory first and then in the ledger, so once
    // the ledger holds it both views have it.
    #expect(await stage.records.until { $0.read(id)?.conversation?.inputFailed == true })
    #expect(try await service.view(id).transferFailed)
    #expect(try await conversations(records: stage.records).view(id).transferFailed)
    #expect(try await service.view(id).journal.turn == 2)
  }
  // @use-case:end conversations.turns.reply-claims-one-expected-turn-before-input#unit-tests.transfer-failure-is-observable-and-durable
}
