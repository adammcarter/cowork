//: @use-case:workers.parity.configured_output_is_extracted
import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("workers.parity.configured_output_is_extracted")
struct ConfiguredOutputIsExtractedTests {
  @Test(arguments: [OutputMode.streamJSONResult, .jsonField])
  func `answer replaces protocol frames`(mode: OutputMode) async throws {
    var row = LaunchStage.minimalRow()
    row.output = mode
    let frame = #"{"type":"result","is_error":false,"subtype":"success","result":"hello\n世界"}"#
    let text = mode == .jsonField ? frame : "{\"type\":\"progress\"}\n" + frame
    let stage = try ParityStage(
      row: row,
      events: [
        .output(.stdout, Data(text.utf8)), .output(
          .stderr,
          Data("diagnostic".utf8),
        ), .exited(0),
      ],
    )
    _ = try await stage.run()
    #expect(await stage.output.read(
      .stdout,
      of: stage.id,
    ).bytes == Data("hello\n世界".utf8))
    #expect(await stage.output.read(
      .stderr,
      of: stage.id,
    ).bytes == Data("diagnostic".utf8))
  }

  @Test func `last verified error result supplies errors`() async throws {
    var row = LaunchStage.minimalRow()
    row.output = .streamJSONResult
    let text = #"{"type":"result","is_error":false,"subtype":"success","result":"old"}"#
      + "\n" + #"{"type":"result","is_error":true,"subtype":"error","errors":["one","two"]}"#
      + "\n{broken"
    let stage = try ParityStage(
      row: row,
      events: [.output(.stdout, Data(text.utf8)), .exited(0)],
    )
    _ = try await stage.run()
    #expect(await stage.output.read(
      .stdout,
      of: stage.id,
    ).bytes == Data("one\ntwo".utf8))
  }

  @Test func `decoded escaped credential is redacted`() async throws {
    var row = LaunchStage.minimalRow()
    row.output = .streamJSONResult
    row.credential = CredentialReference(variable: "WORKER_KEY")
    let stage = try ParityStage(
      row: row,
      events: [
        .output(
          .stdout,
          Data(
            (#"{"type":"result","is_error":false,"subtype":"success","#
              + #""result":"credential-\u0061bcdefghijklmnop"}"#).utf8,
          ),
        ),
        .exited(0),
      ],
      shell: ["WORKER_KEY": "credential-abcdefghijklmnop"],
    )
    _ = try await stage.run()
    #expect(await stage.output.read(
      .stdout,
      of: stage.id,
    ).bytes
      == Data("[cowork-redacted-credential]".utf8))
  }

  @Test(arguments: [OutputMode.streamJSONResult, .jsonField])
  func `malformed structured output is private and absence named`(mode: OutputMode) async throws {
    var row = LaunchStage.minimalRow()
    row.output = mode
    let stage = try ParityStage(
      row: row,
      events: [
        .output(.stdout, Data("{malformed protocol".utf8)), .exited(0),
      ],
    )
    let ending = try await stage.run()
    #expect(ending.reason?.contains("absent") == true)
    #expect(await stage.output.read(
      .stdout,
      of: stage.id,
    ).bytes.isEmpty)
  }
}

//: @use-case:end workers.parity.configured_output_is_extracted
