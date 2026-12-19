import CoworkContract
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

  // @use-case:daemon.inheritance.an-adopted-worker-ends-with-its-answer#unit-tests.a-denial-in-the-kept-stream-becomes-a-message
  @Test func `a denial in an adopted worker's kept stream becomes one denied message`(
  ) async throws {
    let store = MockHeldStorage()
    let record = try await adopted(verdict: "exit_code", in: store)
    try await store.append(Data((declined + codexTurn).utf8), to: .stdout, of: record.id)

    _ = try await follow(record, in: store).settled()

    let messages = await store.read(record.id)?.conversation?.messages ?? []
    #expect(messages.count == 1)
    #expect(messages.first?.kind == .denied)
    #expect(messages.first?.tool == "echo hello")
  }
  // @use-case:end daemon.inheritance.an-adopted-worker-ends-with-its-answer#unit-tests.a-denial-in-the-kept-stream-becomes-a-message
}

private extension AnAdoptedWorkerEndsWithItsAnswerTests {
  /// A codex command the backend declined by policy.
  var declined: String {
    #"{"type":"item.completed","item":{"id":"item_2","type":"command_execution","#
      + #""status":"declined","command":"echo hello","#
      + #""aggregated_output":"approval policy disallowed sandbox approval prompt","#
      + #""exit_code":-1}}"#
      + "\n"
  }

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
