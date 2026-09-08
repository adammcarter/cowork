//: @use-case:conversations.followup.continuation_launches_a_new_dispatch
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.followup.continuation_launches_a_new_dispatch")
struct ContinuationLaunchesANewDispatchTests {
  @Test func `fresh launch request`() async throws {
    let stage = WaitStage()
    let id = await stage.started()
    let next = WaitStage.mint(seed: 2)
    try await stage.records.continueWith("opaque/雪", for: id)
    await stage.settle(id, stage.ending(.succeeded))
    let request = LaunchRequest(
      id: next,
      intent: "new work",
      origin: Origin(session: "new"),
      invocation: InvocationRequest(
        task: "continue",
        workspace: "/explicit",
      ),
    )
    let prepared = try await stage.records.followUp(id, request: request)
    #expect(prepared.row == "c")
    #expect(prepared.request.id == next)
    #expect(prepared.request.invocation.resume == "opaque/雪")
    #expect(prepared.request.origin.session == "new")
    #expect(prepared.request.intent == "new work")
    #expect(await stage.records.read(id)?.continuation == "opaque/雪")
    let live = await stage.started(seed: 3)
    await #expect(throws: ConversationFailure.predecessorRunning) {
      try await stage.records.followUp(live, request: request)
    }
  }

  @Test func `refusals before launch`() async throws {
    let stage = WaitStage()
    let id = await stage.started()
    let request = LaunchRequest(
      id: WaitStage.mint(seed: 2),
      intent: "new",
      origin: Origin(session: "s"),
      invocation: InvocationRequest(task: "continue"),
    )
    await stage.settle(id, stage.ending(.cancelled))
    await #expect(throws: ConversationFailure.noContinuation) {
      try await stage.records.followUp(id, request: request)
    }
    await #expect(throws: ConversationFailure.unknown) {
      try await stage.records.followUp(WaitStage.mint(seed: 99), request: request)
    }
    await #expect(throws: ConversationFailure.sameDispatch) {
      try await stage.records.followUp(request.id, request: request)
    }
  }
}

//: @use-case:end conversations.followup.continuation_launches_a_new_dispatch
