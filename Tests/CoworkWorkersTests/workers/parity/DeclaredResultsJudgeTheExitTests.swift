import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("workers.parity.declared-results-judge-the-exit")
struct DeclaredResultsJudgeTheExitTests {
  // @use-case:workers.parity.declared-results-judge-the-exit#unit-tests.codex-failure-survives-turn-completion
  @Test(arguments: [
    #"{"type":"turn.failed","error":{"message":"failed"}}"#,
    #"{"type":"error","message":"failed"}"#,
    #"{"type":"item.completed","item":{"type":"error","message":"failed"}}"#,
    #"{"type":"item.completed","item":{"type":"error_notice","message":"failed"}}"#,
  ], [
    OutputMode.raw,
    .streamJSONResult,
  ])
  func `codex failure survives turn completion`(frame: String, mode: OutputMode) async throws {
    var row = LaunchStage.minimalRow()
    row.output = mode
    row.verdict = .declaredResult
    let stage = try ParityStage(row: row, events: [
      .output(.stdout, Data((frame + "\n{\"type\":\"turn.completed\"}\n").utf8)),
      .exited(0),
    ])
    let ending = try await stage.run()
    #expect(ending.state == .failed)
    #expect(ending.reason == nil)
  }

  // @use-case:end workers.parity.declared-results-judge-the-exit#unit-tests.codex-failure-survives-turn-completion

  // @use-case:workers.parity.declared-results-judge-the-exit#unit-tests.codex-success-respects-process-exit
  @Test(arguments: [
    Int32(0),
    7,
  ])
  func `codex success respects process exit`(status: Int32) async throws {
    var row = LaunchStage.minimalRow()
    row.verdict = .declaredResult
    let stage = try ParityStage(row: row, events: [
      .output(.stdout, Data("{\"type\":\"turn.completed\"}\n".utf8)),
      .exited(status),
    ])
    let ending = try await stage.run()
    #expect(ending.state == (status == 0 ? .succeeded : .failed))
    #expect(status == 0 ? ending.reason == nil : ending.reason?.contains("contradiction") == true)
  }

  // @use-case:end workers.parity.declared-results-judge-the-exit#unit-tests.codex-success-respects-process-exit

  // @use-case:workers.parity.declared-results-judge-the-exit#unit-tests.declared-failure-beats-exit-status
  @Test(arguments: [OutputMode.raw, .streamJSONResult], [Int32(0), 3])
  func `declared failure beats exit status`(
    mode: OutputMode,
    status: Int32,
  ) async throws {
    var row = LaunchStage.minimalRow()
    row.output = mode
    row.verdict = .declaredResult
    let stage = try ParityStage(
      row: row,
      events: [
        .output(
          .stdout,
          Data(#"{"type":"result","is_error":true,"subtype":"error"}"#
            .utf8),
        ),
        .exited(status),
      ],
    )
    #expect(try await stage.run().state == .failed)
  }

  // @use-case:end workers.parity.declared-results-judge-the-exit#unit-tests.declared-failure-beats-exit-status

  // @use-case:workers.parity.declared-results-judge-the-exit#unit-tests.absence-is-named-and-unsupported-rule-refuses-before-records
  @Test func `absence is named and unsupported rule refuses before records`() async throws {
    var row = LaunchStage.minimalRow()
    row.verdict = .declaredResult
    let stage = try ParityStage(
      row: row,
      events: [.exited(0)],
    )
    #expect(try await stage.run().reason?.contains("stream.result.absent") == true)
    // stop_reason is no verdict v1 knows: the file naming it never loads, so
    // nothing is launched or recorded under it.
    let document = try TOMLDocumentReader().read("""
    schema = 1
    [cli.c]
    approval = "auto"
    executable = "/bin/c"
    args = ["{task}"]
    task_delivery = "argv"
    output = "raw"
    verdict = "stop_reason"
    """)
    guard case let .refused(refusals) = V1Loader().load(document) else {
      Issue.record("stop_reason was accepted")
      return
    }
    #expect(refusals.contains { $0.message.contains("stop_reason") })
  }

  // @use-case:end workers.parity.declared-results-judge-the-exit#unit-tests.absence-is-named-and-unsupported-rule-refuses-before-records

  // @use-case:workers.parity.declared-results-judge-the-exit#unit-tests.declared-success-cannot-hide-a-process-failure
  @Test(arguments: [ProcessEvent.exited(0), .exited(7), .signalled(9)])
  func `declared success cannot hide a process failure`(event: ProcessEvent) async throws {
    var row = LaunchStage.minimalRow()
    row.verdict = .declaredResult
    let stage = try ParityStage(
      row: row,
      events: [
        .output(
          .stdout,
          Data(#"{"type":"result","is_error":false,"subtype":"success"}"#
            .utf8),
        ),
        event,
      ],
    )
    let ending = try await stage.run()
    if case .exited(0) = event {
      #expect(ending.state == .succeeded)
    } else {
      #expect(ending.state == .failed)
      #expect(ending.reason?.contains("contradiction") == true)
    }
  }

  // @use-case:end workers.parity.declared-results-judge-the-exit#unit-tests.declared-success-cannot-hide-a-process-failure

  // @use-case:workers.parity.declared-results-judge-the-exit#unit-tests.exit-code-verdict-ignores-declared-failure-while-extracting-its-answer
  @Test func `exit code verdict ignores declared failure while extracting its answer`(
  ) async throws {
    var row = LaunchStage.minimalRow()
    row.output = .streamJSONResult
    let stage = try ParityStage(
      row: row,
      events: [
        .output(
          .stdout,
          Data(#"{"type":"result","is_error":true,"subtype":"error","errors":["failed"]}"#
            .utf8),
        ),
        .exited(0),
      ],
    )
    let ending = try await stage.run()
    #expect(ending.state == .succeeded)
    #expect(ending.answer == "failed")
  }
  // @use-case:end workers.parity.declared-results-judge-the-exit#unit-tests.exit-code-verdict-ignores-declared-failure-while-extracting-its-answer
}
