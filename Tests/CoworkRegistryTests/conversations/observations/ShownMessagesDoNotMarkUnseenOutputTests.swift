import CoworkContract
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.observations.shown-messages-do-not-mark-unseen-output")
struct ShownMessagesDoNotMarkUnseenOutputTests {
  // @use-case:conversations.observations.shown-messages-do-not-mark-unseen-output#unit-tests.exact-observed-count
  @Test func `exact observed count`() async throws {
    let stage = DispatchStage()
    let id = await stage.started()
    let service = conversations(records: stage.records)
    _ = try await service.perform(.message("first"), for: id)
    _ = try await service.perform(.message("second"), for: id)
    try await service.showedTheCaller(id, count: 1)
    #expect(try await service.view(id).unreadMessages == 1)
    await #expect(throws: ConversationFailure.invalidInput) {
      try await service.showedTheCaller(id, count: 3)
    }
    #expect(try await conversations(records: stage.records).view(id).unreadMessages == 2)
  }

  // @use-case:end conversations.observations.shown-messages-do-not-mark-unseen-output#unit-tests.exact-observed-count

  // @use-case:conversations.observations.shown-messages-do-not-mark-unseen-output#unit-tests.a-denial-counts-as-an-unread-message-like-anything-else-the-worker-said
  @Test func `a denial counts as an unread message like anything else the worker said`(
  ) async throws {
    let stage = DispatchStage()
    let id = await stage.started()
    let service = conversations(records: stage.records)
    _ = try await service.perform(.message("first"), for: id)
    _ = try await service.perform(
      .denied(tool: "Bash", reason: "policy: this sandbox forbids Bash"), for: id,
    )
    #expect(try await service.view(id).unreadMessages == 2)
    let journal = try await service.view(id).journal
    #expect(journal.messages.last?.kind == .denied)
    #expect(journal.messages.last?.tool == "Bash")
    try await service.showedTheCaller(id, count: 2)
    #expect(try await service.view(id).unreadMessages == 0)
  }

  // @use-case:end conversations.observations.shown-messages-do-not-mark-unseen-output#unit-tests.a-denial-counts-as-an-unread-message-like-anything-else-the-worker-said

  // @use-case:conversations.observations.shown-messages-do-not-mark-unseen-output#unit-tests.independent-callers-have-independent-read-marks
  @Test func `independent callers have independent read marks`() async throws {
    let stage = DispatchStage()
    let id = await stage.started()
    let service = conversations(records: stage.records)
    _ = try await service.perform(.message("message"), for: id)
    try await service.showedTheCaller(id, count: 1, caller: "one")
    #expect(try await service.view(id, caller: "one").unreadMessages == 0)
    #expect(try await service.view(id, caller: "two").unreadMessages == 1)
  }
  // @use-case:end conversations.observations.shown-messages-do-not-mark-unseen-output#unit-tests.independent-callers-have-independent-read-marks
}
