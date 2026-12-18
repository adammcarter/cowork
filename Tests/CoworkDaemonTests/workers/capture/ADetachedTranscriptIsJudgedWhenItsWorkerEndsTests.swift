import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon

@Suite("workers.capture.a-detached-transcript-is-judged-when-its-worker-ends")
struct ADetachedTranscriptIsJudgedWhenItsWorkerEndsTests {
  // @use-case:workers.capture.a-detached-transcript-is-judged-when-its-worker-ends#unit-tests.a-successor-reads-the-answer
  @Test
  func `a successor that adopted the worker reads the same answer`() async throws {
    let stage = try DaemonStage()
    var record = stage.leftRunning(1)
    record.outputRule = "stream_json_result"
    record.verdictRule = "exit_code"
    record.launchFacts = LaunchFacts(
      backendFingerprint: "f",
      workers: "detached",
      attachmentProvenance: .explicit,
    )
    let store = MockHeldStorage()
    try await store.create(record)
    try await store.append(Self.transcript, to: .stdout, of: record.id)
    let handle = AdoptedLaunch(
      record: record,
      pid: 999_999,
      records: store,
      output: store,
      observing: ImmediateObservation(.exited(status: 0)),
      sealSecrets: [Self.secret],
    )

    let ending = try await handle.settled()

    #expect(ending.state == .succeeded)
    #expect(ending.answer == "391 [cowork-redacted-credential]")
    #expect(ending.reason?.hasPrefix("adopted process exited") == true)
  }
  // @use-case:end workers.capture.a-detached-transcript-is-judged-when-its-worker-ends#unit-tests.a-successor-reads-the-answer
}

private extension ADetachedTranscriptIsJudgedWhenItsWorkerEndsTests {
  static let secret = "sk-detached-credential-0123456789"

  /// What a codex worker writes: its answer is the last agent message of the turn.
  static let transcript = Data("""
  {"type":"thread.started","thread_id":"t"}
  {"type":"turn.started"}
  {"type":"item.completed","item":{"id":"item_1","type":"agent_message","text":"391 \(secret)"}}
  {"type":"turn.completed","usage":{"input_tokens":1,"output_tokens":1}}

  """.utf8)
}
