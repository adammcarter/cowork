import CoworkContract
import CoworkRegistry
import CoworkWorkers
import Testing
import TestSupport

@Suite("workers.capture.a-resume-handle-starts-with-a-letter-or-digit")
struct AResumeHandleStartsWithALetterOrDigitTests {
  // @use-case:workers.capture.a-resume-handle-starts-with-a-letter-or-digit#unit-tests.a-stored-handle-that-is-not-one-is-no-continuation
  @Test func `a stored handle that is not one is no continuation`() async throws {
    let stage = DispatchStage()
    let id = await stage.started()
    try await stage.records.continueWith("--resume-all", for: id)
    await stage.settle(id, stage.ending(.succeeded))
    await #expect(throws: ConversationFailure.noContinuation) {
      try await stage.records.followUp(id, request: LaunchRequest(
        id: RecordStage.mint(seed: 2),
        intent: "resume",
        origin: Origin(session: "s"),
        invocation: InvocationRequest(task: "continue"),
      ))
    }
  }
  // @use-case:end workers.capture.a-resume-handle-starts-with-a-letter-or-digit#unit-tests.a-stored-handle-that-is-not-one-is-no-continuation
}
