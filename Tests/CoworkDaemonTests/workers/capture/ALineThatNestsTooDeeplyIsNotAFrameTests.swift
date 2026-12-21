import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon

@Suite("workers.capture.a-line-that-nests-too-deeply-is-not-a-frame")
struct ALineThatNestsTooDeeplyIsNotAFrameTests {
  // @use-case:workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.a-successor-settles-a-kept-stream-that-holds-a-deep-line
  @Test func `a successor settles a kept stream that holds a deep line`() async throws {
    let store = MockHeldStorage()
    var record = try DaemonStage().leftRunning(1)
    record.outputRule = "stream_json_result"
    record.verdictRule = "exit_code"
    record.launchFacts = LaunchFacts(
      backendFingerprint: "cw-fp-test",
      workers: "detached",
      backendSnapshot: BackendSnapshot(fields: [
        BackendField(name: "continuation_field", value: "thread_id"),
      ]),
    )
    try await store.create(record)
    let lines = [
      #"{"type":"thread.started","thread_id":"thread-1"}"#,
      #"{"type":"turn.started"}"#,
      #"{"type":"item.completed","item":{"type":"agent_message","text":"391"}}"#,
      #"{"type":"turn.completed"}"#,
      "{\"thread_id\":\"deep\",\"value\":\(NestedJSON.objects(100))}",
    ]
    try await store.append(
      Data(lines.map { $0 + "\n" }.joined().utf8),
      to: .stdout,
      of: record.id,
    )
    let adopted: any LaunchHandle = AdoptedLaunch(
      record: record,
      pid: 999_999,
      records: store,
      output: store,
      observing: ImmediateObservation(),
    )

    let ending = try await adopted.settled()

    #expect(ending.state == .succeeded)
    #expect(ending.answer == "391")
    #expect(await store.read(record.id)?.continuation == "thread-1")
  }
  // @use-case:end workers.capture.a-line-that-nests-too-deeply-is-not-a-frame#unit-tests.a-successor-settles-a-kept-stream-that-holds-a-deep-line
}
