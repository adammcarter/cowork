//: @use-case:conversations.refusals.ended_unknown_and_storage_faults_are_named
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.refusals.ended_unknown_and_storage_faults_are_named")
struct EndedUnknownAndStorageFaultsAreNamedTests {
  @Test(arguments: [DispatchState.succeeded, .failed, .cancelled, .timedOut, .lost])
  func ended(_ state: DispatchState) async throws {
    let stage = WaitStage()
    let id = await stage.started()
    let service = conversations(records: stage.records)
    _ = try await service.perform(.ask("old"), for: id)
    await stage.settle(id, stage.ending(state))
    await #expect(throws: ConversationFailure.ended(state)) {
      try await service.perform(.answer(number: 1, text: "late"), for: id)
    }
    await #expect(throws: ConversationFailure.unknown) {
      try await service.perform(.ask("absent"), for: WaitStage.mint(seed: 42))
    }
    #expect(await service.question(for: id) == nil)
  }

  @Test func `unreadable is not unknown`() async throws {
    let stage = WaitStage()
    let id = await stage.started()
    let service = conversations(records: MockReadRefusingRecords(stage.records))
    await #expect(throws: ConversationFailure.storage(.unreadable(id, "read refused"))) {
      try await service.perform(.ask("cannot read"), for: id)
    }
  }

  @Test func `one shot is not A lost driver`() async throws {
    let stage = WaitStage()
    let id = await stage.started()
    let service = conversations(records: stage.records)
    await #expect(throws: ConversationFailure.notConversation) {
      try await service.perform(.reply(expected: 1, text: "no conversation"), for: id)
    }
  }
}

//: @use-case:end conversations.refusals.ended_unknown_and_storage_faults_are_named
