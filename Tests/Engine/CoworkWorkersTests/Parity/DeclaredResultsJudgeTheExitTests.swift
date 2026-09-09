//: @use-case:workers.parity.declared_results_judge_the_exit
import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("workers.parity.declared_results_judge_the_exit")
struct DeclaredResultsJudgeTheExitTests {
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

  @Test func `absence is named and unsupported rule refuses before records`() async throws {
    var row = LaunchStage.minimalRow()
    row.verdict = .declaredResult
    let stage = try ParityStage(
      row: row,
      events: [.exited(0)],
    )
    #expect(try await stage.run().reason?.contains("stream.result.absent") == true)
    row.verdict = .stopReason
    let unsupported = LaunchStage(row: row)
    do {
      _ = try await unsupported.launch()
      Issue.record("stop_reason was accepted")
    } catch { #expect(String(describing: error).contains("stop_reason")) }
    #expect(await unsupported.records.list().isEmpty)
    #expect(await unsupported.spawner.specs.isEmpty)
  }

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
    #expect(try await stage.run().state == .succeeded)
    #expect(await stage.output.read(
      .stdout,
      of: stage.id,
    ).bytes == Data("failed".utf8))
  }
}

//: @use-case:end workers.parity.declared_results_judge_the_exit
