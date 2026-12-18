import CoworkConfig
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.capture.a-detached-transcript-is-judged-when-its-worker-ends")
struct ADetachedTranscriptIsJudgedWhenItsWorkerEndsTests {
  // @use-case:workers.capture.a-detached-transcript-is-judged-when-its-worker-ends#unit-tests.the-launching-daemon-reads-the-answer
  @Test
  func `the daemon that launched it reads the answer from what the kernel wrote`() async throws {
    let (run, handle) = try await launch(writing: Self.result("391 \(Self.secret)"))

    await handle.exit()
    let ending = try await run.settled()

    #expect(ending.state == .succeeded)
    #expect(ending.answer == "391 [cowork-redacted-credential]")
  }

  // @use-case:end workers.capture.a-detached-transcript-is-judged-when-its-worker-ends#unit-tests.the-launching-daemon-reads-the-answer

  // @use-case:workers.capture.a-detached-transcript-is-judged-when-its-worker-ends#unit-tests.no-result-is-said-as-an-attached-run-says-it
  @Test
  func `a transcript with no result says so as an attached run would`() async throws {
    let (run, handle) = try await launch(writing: Data("{\"type\":\"turn.started\"}\n".utf8))

    await handle.exit()
    let ending = try await run.settled()

    #expect(ending.state == .succeeded)
    #expect(ending.answer == nil)
    #expect(ending.reason == "stream.result.absent")
  }

  // @use-case:end workers.capture.a-detached-transcript-is-judged-when-its-worker-ends#unit-tests.no-result-is-said-as-an-attached-run-says-it

  // @use-case:workers.capture.a-detached-transcript-is-judged-when-its-worker-ends#unit-tests.a-chosen-ending-keeps-its-state
  @Test
  func `an ending chosen before the exit keeps its state and reads no answer`() async throws {
    let (run, _) = try await launch(writing: Self.result("391"))

    await run.cancel()
    let ending = try await run.settled()

    #expect(ending.state == .cancelled)
    #expect(ending.answer == nil)
  }
  // @use-case:end workers.capture.a-detached-transcript-is-judged-when-its-worker-ends#unit-tests.a-chosen-ending-keeps-its-state
}

private extension ADetachedTranscriptIsJudgedWhenItsWorkerEndsTests {
  static let secret = "sk-detached-credential-0123456789"

  static func result(_ answer: String) -> Data {
    let line = "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,"
      + "\"result\":\"\(answer)\"}\n"
    return Data(line.utf8)
  }

  /// A detached launch whose worker has already written `transcript` straight
  /// to the record, as the kernel does, and has not yet been seen to exit.
  func launch(writing transcript: Data) async throws -> (Run, MockKernelHandle) {
    let store = MockHeldStorage()
    let id = WaitStage.mint()
    try await store.create(WaitStage.record(id))
    try await store.append(transcript, to: .stdout, of: id)
    let handle = MockKernelHandle()
    let run = Run(
      id: id,
      handle: handle,
      settler: Settler(
        id: id,
        records: store,
        output: store,
        files: MemoryLaunchFiles(),
      ),
      output: store,
      capture: WorkerCapture(
        mode: .streamJSONResult,
        secrets: [Self.secret],
      ),
    )
    await run.follow(timeout: nil, clock: ManualClock())
    return (run, handle)
  }
}
