import CoworkContract
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.refusals.ended-unknown-and-storage-faults-are-named")
struct EndedUnknownAndStorageFaultsAreNamedTests {
  // @use-case:conversations.refusals.ended-unknown-and-storage-faults-are-named#unit-tests.ended
  @Test(arguments: [DispatchState.succeeded, .failed, .cancelled, .timedOut, .lost])
  func ended(_ state: DispatchState) async throws {
    let stage = DispatchStage()
    let id = await stage.started()
    let service = conversations(records: stage.records)
    _ = try await service.perform(.ask("old"), for: id)
    await stage.settle(id, stage.ending(state))
    await #expect(throws: ConversationFailure.ended(state)) {
      try await service.perform(.answer(number: 1, text: "late"), for: id)
    }
    await #expect(throws: ConversationFailure.unknown) {
      try await service.perform(.ask("absent"), for: RecordStage.mint(seed: 42))
    }
    #expect(await service.question(for: id) == nil)
  }

  // @use-case:end conversations.refusals.ended-unknown-and-storage-faults-are-named#unit-tests.ended

  // @use-case:conversations.refusals.ended-unknown-and-storage-faults-are-named#unit-tests.unreadable-is-not-unknown
  @Test func `unreadable is not unknown`() async throws {
    let stage = DispatchStage()
    let id = await stage.started()
    let service = conversations(records: MockReadRefusingRecords(stage.records))
    await #expect(throws: ConversationFailure.storage(.unreadable(id, "read refused"))) {
      try await service.perform(.ask("cannot read"), for: id)
    }
  }

  // @use-case:end conversations.refusals.ended-unknown-and-storage-faults-are-named#unit-tests.unreadable-is-not-unknown

  // @use-case:conversations.refusals.ended-unknown-and-storage-faults-are-named#unit-tests.one-shot-is-not-a-lost-driver
  @Test func `one shot is not A lost driver`() async throws {
    let stage = DispatchStage()
    let id = await stage.started()
    let service = conversations(records: stage.records)
    await #expect(throws: ConversationFailure.notConversation) {
      try await service.perform(.reply(expected: 1, text: "no conversation"), for: id)
    }
  }
  // @use-case:end conversations.refusals.ended-unknown-and-storage-faults-are-named#unit-tests.one-shot-is-not-a-lost-driver
}
