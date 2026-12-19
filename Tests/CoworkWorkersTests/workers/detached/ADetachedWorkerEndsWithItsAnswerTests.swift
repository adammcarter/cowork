import CoworkConfig
import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.detached.a-detached-worker-ends-with-its-answer")
struct ADetachedWorkerEndsWithItsAnswerTests {
  // @use-case:workers.detached.a-detached-worker-ends-with-its-answer#unit-tests.the-kept-stream-gives-the-answer
  @Test func `the record carries the answer and continuation its kept stream gave`() async throws {
    let clock = ManualClock()
    let stage = LaunchStage(row: row(), script: lingering(), clock: clock)

    let handle = try await stage.launch()
    try await keep(turn(answering: "391"), for: stage)
    await clock.advance(by: .seconds(1), onceParked: 1)
    let ending = try await handle.settled()

    #expect(ending.state == .succeeded)
    #expect(ending.answer == "391")
    #expect(ending.reason == nil)
    #expect(await stage.records.read(stage.id)?.continuation == "thread-1")
  }

  // @use-case:end workers.detached.a-detached-worker-ends-with-its-answer#unit-tests.the-kept-stream-gives-the-answer

  // @use-case:workers.detached.a-detached-worker-ends-with-its-answer#unit-tests.a-declared-error-fails-the-dispatch
  @Test func `a declared error in the kept stream fails the dispatch`() async throws {
    let clock = ManualClock()
    var declaring = row()
    declaring.verdict = .declaredResult
    let stage = LaunchStage(row: declaring, script: lingering(), clock: clock)

    let handle = try await stage.launch()
    try await keep(
      #"{"type":"result","subtype":"error","is_error":true,"result":"it broke"}"# + "\n",
      for: stage,
    )
    await clock.advance(by: .seconds(1), onceParked: 1)
    let ending = try await handle.settled()

    #expect(ending.state == .failed)
    #expect(ending.answer == "it broke")
  }

  // @use-case:end workers.detached.a-detached-worker-ends-with-its-answer#unit-tests.a-declared-error-fails-the-dispatch

  // @use-case:workers.detached.a-detached-worker-ends-with-its-answer#unit-tests.a-huge-kept-stream-is-read-in-bounded-chunks
  @Test func `a kept stream far larger than a chunk is fed in bounded chunks, never whole`(
  ) async throws {
    let records = MemoryRecordStore()
    let output = MockReadRecordingOutput(wrapping: MemoryOutputStore(records: records))
    let record = kept(rule: "stream_json_result")
    try await records.create(record)
    let filler = String(repeating: #"{"type":"turn.started"}"# + "\n", count: 40000)
    try await output.append(
      Data((filler + turn(answering: "391")).utf8),
      to: .stdout,
      of: record.id,
    )
    let judge = try #require(KeptStreamJudge(record: record, secrets: []))

    let judged = await judge.judge(
      Ending(state: .succeeded, at: Date(), exitStatus: 0),
      of: record.id,
      keptIn: output,
    )

    #expect(judged.ending.answer == "391")
    #expect(await output.wholeReads.isEmpty)
    #expect(await output.rangedReads.count > 1)
    #expect(await output.rangedReads.allSatisfy { $0 <= 65536 })
  }

  // @use-case:end workers.detached.a-detached-worker-ends-with-its-answer#unit-tests.a-huge-kept-stream-is-read-in-bounded-chunks

  // @use-case:workers.detached.a-detached-worker-ends-with-its-answer#unit-tests.a-denial-in-the-kept-stream-becomes-a-message
  @Test func `a denial in the kept stream becomes one denied message`() async throws {
    let clock = ManualClock()
    let stage = LaunchStage(row: row(), script: lingering(), clock: clock)

    let handle = try await stage.launch()
    try await keep(declined + turn(answering: "391"), for: stage)
    await clock.advance(by: .seconds(1), onceParked: 1)
    _ = try await handle.settled()

    let messages = await stage.records.read(stage.id)?.conversation?.messages ?? []
    #expect(messages.count == 1)
    #expect(messages.first?.kind == .denied)
    #expect(messages.first?.tool == "echo hello")
    #expect(messages.first?.reason == "approval policy disallowed sandbox approval prompt")
  }

  // @use-case:end workers.detached.a-detached-worker-ends-with-its-answer#unit-tests.a-denial-in-the-kept-stream-becomes-a-message

  // @use-case:workers.detached.a-detached-worker-ends-with-its-answer#unit-tests.a-silent-stream-is-absent-once
  @Test func `a kept stream with no result says so exactly once`() async throws {
    let clock = ManualClock()
    var declaring = row()
    declaring.verdict = .declaredResult
    let stage = LaunchStage(row: declaring, script: lingering(), clock: clock)

    let handle = try await stage.launch()
    await clock.advance(by: .seconds(1), onceParked: 1)
    let ending = try await handle.settled()

    let reasons = (ending.reason ?? "").components(separatedBy: "stream.result.absent")
    #expect(reasons.count == 2)
    #expect(ending.answer == nil)
  }

  // @use-case:end workers.detached.a-detached-worker-ends-with-its-answer#unit-tests.a-silent-stream-is-absent-once

  // @use-case:workers.detached.a-detached-worker-ends-with-its-answer#unit-tests.a-stopped-worker-keeps-its-continuation
  @Test func `a stopped detached worker keeps the continuation its stream named`() async throws {
    let stage = LaunchStage(row: row(), script: lingering(), clock: ManualClock())

    let handle = try await stage.launch()
    try await keep(#"{"type":"thread.started","thread_id":"thread-1"}"# + "\n", for: stage)
    await handle.cancel()
    let ending = try await handle.settled()

    #expect(ending.state == .cancelled)
    #expect(await stage.records.read(stage.id)?.continuation == "thread-1")
  }

  // @use-case:end workers.detached.a-detached-worker-ends-with-its-answer#unit-tests.a-stopped-worker-keeps-its-continuation

  // @use-case:workers.detached.a-detached-worker-ends-with-its-answer#unit-tests.a-stopped-worker-publishes-its-denials
  @Test func `a stopped detached worker publishes the denials its stream reported`(
  ) async throws {
    let stage = LaunchStage(row: row(), script: lingering(), clock: ManualClock())

    let handle = try await stage.launch()
    let started = #"{"type":"thread.started","thread_id":"thread-1"}"# + "\n"
    try await keep(started + declined, for: stage)
    await handle.cancel()
    let ending = try await handle.settled()

    let record = await stage.records.read(stage.id)
    let denied = record?.conversation?.messages.filter { $0.kind == .denied } ?? []
    #expect(ending.state == .cancelled)
    #expect(denied.count == 1)
    #expect(denied.first?.tool == "echo hello")
    #expect(record?.continuation == "thread-1")
  }

  // @use-case:end workers.detached.a-detached-worker-ends-with-its-answer#unit-tests.a-stopped-worker-publishes-its-denials

  // @use-case:workers.detached.a-detached-worker-ends-with-its-answer#unit-tests.a-stopped-worker-is-read-once
  @Test func `a stopped detached worker's kept stream is walked once`() async throws {
    let records = MemoryRecordStore()
    let output = MockReadRecordingOutput(wrapping: MemoryOutputStore(records: records))
    let record = kept(rule: "stream_json_result")
    try await records.create(record)
    let started = #"{"type":"thread.started","thread_id":"thread-1"}"# + "\n"
    let filler = String(repeating: #"{"type":"turn.started"}"# + "\n", count: 7000)
    let stream = Data((started + declined + filler).utf8)
    try await output.append(stream, to: .stdout, of: record.id)
    let judge = try #require(KeptStreamJudge(record: record, secrets: []))
    let settler = Settler(
      id: record.id,
      records: records,
      output: output,
      files: MemoryLaunchFiles(),
      keptStream: judge,
    )
    let stop = Ending(state: .cancelled, at: Date(), reason: "cancelled")

    _ = try await settler.decide(stop)
    await settler.settle(stop)
    let ending = try await settler.settled()

    let onePass = (stream.count + KeptStreamJudge.chunk - 1) / KeptStreamJudge.chunk + 1
    let denied = await records.read(record.id)?.conversation?.messages
      .filter { $0.kind == .denied } ?? []
    #expect(stream.count > 2 * KeptStreamJudge.chunk)
    #expect(await output.rangedReads.count == onePass)
    #expect(ending.state == .cancelled)
    #expect(denied.count == 1)
    #expect(await records.read(record.id)?.continuation == "thread-1")
  }

  // @use-case:end workers.detached.a-detached-worker-ends-with-its-answer#unit-tests.a-stopped-worker-is-read-once

  // @use-case:workers.detached.a-detached-worker-ends-with-its-answer#unit-tests.the-answer-is-redacted-and-the-transcript-untouched
  @Test func `the answer and the sealed transcript are redacted as an attached pipe redacts them`(
  ) async throws {
    let secret = "detached-answer-credential-0123456789"
    let clock = ManualClock()
    var credentialed = row()
    credentialed.credential = CredentialReference(variable: "KEY")
    let stage = LaunchStage(
      row: credentialed,
      script: lingering(),
      shell: ["KEY": secret],
      clock: clock,
    )
    let kept = turn(answering: "the key is \(secret)")

    let handle = try await stage.launch()
    try await keep(kept, for: stage)
    await clock.advance(by: .seconds(1), onceParked: 1)
    let ending = try await handle.settled()

    var attachedRow = credentialed
    attachedRow.attachment = .attached
    let attached = LaunchStage(
      row: attachedRow,
      script: MockSpawner.Script(stdout: Data(kept.utf8)),
      shell: ["KEY": secret],
    )
    _ = try await attached.launch().settled()
    let piped = await attached.output.read(.stdout, of: attached.id).bytes
    let sealed = await stage.output.read(.stdout, of: stage.id).bytes

    #expect(ending.answer == "the key is [cowork-redacted-credential]")
    #expect(sealed == piped)
    #expect(!String(decoding: sealed, as: UTF8.self).contains(secret))
  }
  // @use-case:end workers.detached.a-detached-worker-ends-with-its-answer#unit-tests.the-answer-is-redacted-and-the-transcript-untouched
}

private extension ADetachedWorkerEndsWithItsAnswerTests {
  /// A detached stream_json_result row, as codex is configured.
  func row() -> CLI {
    var row = LaunchStage.minimalRow()
    row.output = .streamJSONResult
    row.continuationField = "thread_id"
    row.attachment = .detached
    return row
  }

  /// A worker that writes nothing through cowork and exits 0 once the dial turns.
  func lingering() -> MockSpawner.Script {
    MockSpawner.Script(ending: .exited(0), lingers: .seconds(1))
  }

  /// What the kernel would have written to the kept stdout while the worker ran.
  func keep(_ text: String, for stage: LaunchStage) async throws {
    try await stage.output.append(Data(text.utf8), to: .stdout, of: stage.id)
  }

  /// A record frozen as admission freezes a detached codex row.
  func kept(rule: String) -> Record {
    var random = SeededGenerator(seed: 7)
    var record = Record(
      id: DispatchID(minting: &random, at: 1),
      backend: "codex",
      intent: "Read the kept stream",
      origin: Origin(session: "s"),
      startedAt: Date(timeIntervalSince1970: 1_725_000_000),
    )
    record.outputRule = rule
    record.verdictRule = "exit_code"
    record.launchFacts = LaunchFacts(
      backendFingerprint: "cw-fp-test",
      workers: "detached",
      backendSnapshot: BackendSnapshot(fields: [
        BackendField(name: "continuation_field", value: "thread_id"),
      ]),
    )
    return record
  }

  /// A codex command the backend declined by policy, as codex 0.5 writes it.
  var declined: String {
    #"{"type":"item.completed","item":{"id":"item_2","type":"command_execution","#
      + #""status":"declined","command":"echo hello","#
      + #""aggregated_output":"approval policy disallowed sandbox approval prompt","#
      + #""exit_code":-1}}"#
      + "\n"
  }

  /// One codex turn, as `codex exec --json` writes it. The answer is plain text.
  func turn(answering answer: String) -> String {
    [
      #"{"type":"thread.started","thread_id":"thread-1"}"#,
      #"{"type":"turn.started"}"#,
      #"{"type":"item.completed","item":{"id":"i0","type":"agent_message","text":"\#(answer)"}}"#,
      #"{"type":"turn.completed","usage":{"input_tokens":1,"output_tokens":1}}"#,
    ].joined(separator: "\n") + "\n"
  }
}
