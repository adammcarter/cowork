import CoworkFiles
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon

@Suite("daemon.inheritance.an-adopted-worker-ends-with-its-answer")
struct AnAdoptedWorkerEndsWithItsAnswerTests {
  // @use-case:daemon.inheritance.an-adopted-worker-ends-with-its-answer#unit-tests.the-frozen-output-rule-reads-the-answer
  @Test func `the output rule frozen on the record reads the answer from the kept stream`(
  ) async throws {
    let store = MockHeldStorage()
    let record = try await adopted(verdict: "exit_code", in: store)
    try await store.append(Data(codexTurn.utf8), to: .stdout, of: record.id)

    let ending = try await follow(record, in: store).settled()

    #expect(ending.state == .succeeded)
    #expect(ending.answer == "391")
    #expect(await store.read(record.id)?.continuation == "thread-1")
  }

  // @use-case:end daemon.inheritance.an-adopted-worker-ends-with-its-answer#unit-tests.the-frozen-output-rule-reads-the-answer

  // @use-case:daemon.inheritance.an-adopted-worker-ends-with-its-answer#unit-tests.a-declared-error-fails-the-adopted-dispatch
  @Test func `a declared error in the kept stream fails the adopted dispatch`() async throws {
    let store = MockHeldStorage()
    let record = try await adopted(verdict: "declared_result", in: store)
    let declared = #"{"type":"result","subtype":"error","is_error":true,"result":"it broke"}"#
    try await store.append(Data(declared.utf8), to: .stdout, of: record.id)

    let ending = try await follow(record, in: store).settled()

    #expect(ending.state == .failed)
    #expect(ending.answer == "it broke")
  }
  // @use-case:end daemon.inheritance.an-adopted-worker-ends-with-its-answer#unit-tests.a-declared-error-fails-the-adopted-dispatch
}

private extension AnAdoptedWorkerEndsWithItsAnswerTests {
  var codexTurn: String {
    [
      #"{"type":"thread.started","thread_id":"thread-1"}"#,
      #"{"type":"turn.started"}"#,
      #"{"type":"item.completed","item":{"id":"item_0","type":"agent_message","text":"391"}}"#,
      #"{"type":"turn.completed","usage":{"input_tokens":1,"output_tokens":1}}"#,
    ].joined(separator: "\n") + "\n"
  }

  /// A record a gone daemon launched on a stream_json_result row, frozen as admission froze it.
  func adopted(verdict: String, in store: MockHeldStorage) async throws -> Record {
    var record = try DaemonStage().leftRunning(1)
    record.outputRule = "stream_json_result"
    record.verdictRule = verdict
    record.launchFacts = LaunchFacts(
      backendFingerprint: "cw-fp-test",
      workers: "detached",
      backendSnapshot: BackendSnapshot(fields: [
        BackendField(name: "continuation_field", value: "thread_id"),
      ]),
    )
    try await store.create(record)
    return record
  }

  /// The adopted process is observed to exit 0 at once.
  func follow(_ record: Record, in store: MockHeldStorage) -> any LaunchHandle {
    AdoptedLaunch(
      record: record,
      pid: 999_999,
      records: store,
      output: store,
      observing: ImmediateObservation(),
    )
  }
}
