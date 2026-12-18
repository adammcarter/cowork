import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport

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

  // @use-case:workers.detached.a-detached-worker-ends-with-its-answer#unit-tests.the-answer-is-redacted-and-the-transcript-untouched
  @Test func `the answer is redacted and the kept transcript is not written again`() async throws {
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

    #expect(ending.answer == "the key is [cowork-redacted-credential]")
    #expect(await stage.output.read(.stdout, of: stage.id).bytes == Data(kept.utf8))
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
