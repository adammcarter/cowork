//: @use-case:workers.parity.configured_output_is_extracted
import CoworkConfig
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.parity.configured_output_is_extracted")
struct ConfiguredOutputIsExtractedTests {
  @Test(arguments: [
    "",
    "雪",
    "line\n",
  ])
  func `capture separates answers only between turns`(_ answer: String) throws {
    var capture = WorkerCapture(mode: .streamJSONResult, sessionProtocol: .streamJSON)
    var transcript = Data()
    for turn in 1 ... 3 {
      let frame = try JSONSerialization.data(withJSONObject: [
        "type": "result",
        "subtype": "success",
        "is_error": false,
        "result": answer,
      ]) + Data([10])
      _ = capture.consume(frame, stream: .stdout)
      transcript.append(capture.turnOutput())
      #expect(capture.turnOutput().isEmpty)
      #expect(transcript ==
        Data(Array(repeating: answer, count: turn).joined(separator: "\n").utf8))
      capture.beginTurn()
    }
  }

  @Test(arguments: [
    "claude",
    "codex",
    "cursor",
    "grok",
    "opencode",
  ])
  func `documented backend transcript extraction and boundaries`(_ backend: String) async throws {
    let url = try #require(Bundle.module.url(
      forResource: backend,
      withExtension: "jsonl",
      subdirectory: "Fixtures/Streams",
    ))
    let bytes = try Data(contentsOf: url)
    let field = backend == "codex" ? "thread_id"
      : backend == "opencode" ? "sessionID" : "session_id"
    for split in 0 ... bytes.count {
      var parser: any StreamParsing = StreamParser(
        mode: .streamJSONResult,
        field: field,
        sessionProtocol: .streamJSON,
      )
      parser.consume(bytes.prefix(split))
      parser.consume(bytes.dropFirst(split))
      parser.finish()
      #expect(parser.continuation == backend + "-thread")
      #expect(parser.answer == (backend == "opencode" ? nil : "Answer 雪"))
      #expect(parser.boundaries == (backend == "opencode" ? 0 : 1))
      #expect(parser.diagnostics == (backend == "opencode" ? ["stream.result.absent"] : []))
    }
    var row = LaunchStage.minimalRow()
    row.output = backend == "opencode" ? .raw : .streamJSONResult
    row.continuationField = field
    let stage = try ParityStage(row: row, events: [.output(.stdout, bytes), .exited(0)])
    #expect(try await stage.run().state == .succeeded)
    #expect(await stage.output.read(.stdout, of: stage.id)
      .bytes == (backend == "opencode" ? bytes : Data("Answer 雪".utf8)))
    #expect(await stage.records.read(stage.id)?.continuation == backend + "-thread")
  }

  @Test func `an unfinished next turn cannot publish the previous result`() {
    for start in ["{\"type\":\"turn.started\"}", "{\"type\":\"system\",\"subtype\":\"init\"}"] {
      var parser: any StreamParsing = StreamParser(mode: .streamJSONResult, field: "thread_id")
      parser.consume(Data((codexTranscript(noise: false) + start + "\n").utf8))
      parser.finish()
      #expect(parser.answer == nil)
      #expect(parser.diagnostics.contains("stream.result.absent"))
    }
  }

  @Test func `codex transcript survives every byte split`() {
    let bytes = Data(codexTranscript(noise: true).utf8)
    for split in 0 ... bytes.count {
      var parser: any StreamParsing = StreamParser(mode: .streamJSONResult, field: "thread_id")
      parser.consume(bytes.prefix(split))
      parser.consume(bytes.dropFirst(split))
      parser.finish()
      #expect(parser.answer == "PONG")
      #expect(parser.diagnostics.isEmpty)
      #expect(parser.continuation == "01a0850f-f3d5-7ce1-bc21-d000b870ebbc")
    }
  }

  @Test func `incomplete codex turn retains fallback`() async throws {
    var row = LaunchStage.minimalRow()
    row.output = .streamJSONResult
    let text = #"{"type":"item.completed","item":{"type":"agent_message","text":"pending"}}"#
    let stage = try ParityStage(row: row, events: [
      .output(.stdout, Data(text.utf8)),
      .exited(0),
    ])
    #expect(try await stage.run().reason?.contains("stream.result.absent") == true)
    #expect(await stage.output.read(.stdout, of: stage.id).bytes == Data(text.utf8))
  }

  @Test(arguments: [
    false,
    true,
  ])
  func `codex transcript extracts final text and continuation`(noise: Bool) async throws {
    var row = LaunchStage.minimalRow()
    row.output = .streamJSONResult
    row.continuationField = "thread_id"
    let text = codexTranscript(noise: noise)
    let stage = try ParityStage(row: row, events: [
      .output(.stdout, Data(text.utf8)),
      .exited(0),
    ])
    let ending = try await stage.run()
    #expect(ending.state == .succeeded)
    #expect(ending.reason == nil)
    #expect(await stage.output.read(.stdout, of: stage.id).bytes == Data("PONG".utf8))
    #expect(await stage.records.read(stage.id)?.continuation ==
      "01a0850f-f3d5-7ce1-bc21-d000b870ebbc")
  }

  @Test func `codex failed turn extracts the error`() async throws {
    var row = LaunchStage.minimalRow()
    row.output = .streamJSONResult
    let stage = try ParityStage(row: row, events: [
      .output(.stdout, Data(
        #"{"type":"turn.failed","error":{"message":"rate limited"}}"#.utf8,
      )),
      .exited(0),
    ])
    #expect(try await stage.run().state == .succeeded)
    #expect(await stage.output.read(.stdout, of: stage.id).bytes == Data("rate limited".utf8))
  }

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

  @Test(arguments: [OutputMode.streamJSONResult, .jsonField])
  func `foreign frames retain redacted fallback`(mode: OutputMode) async throws {
    var row = LaunchStage.minimalRow()
    row.output = mode
    row.credential = CredentialReference(variable: "WORKER_KEY")
    let secret = "credential-abcdefghijklmnop"
    let text = "{\"foreign\":\"" + secret + "\"}\n"
    let stage = try ParityStage(
      row: row,
      events: [
        .output(.stdout, Data(text.prefix(20).utf8)),
        .output(.stdout, Data(text.dropFirst(20).utf8)),
        .exited(0),
      ],
      shell: ["WORKER_KEY": secret],
    )
    let ending = try await stage.run()
    let bytes = await stage.output.read(.stdout, of: stage.id).bytes
    #expect(String(decoding: bytes, as: UTF8.self) ==
      "{\"foreign\":\"[cowork-redacted-credential]\"}\n")
    #expect(ending.reason?.contains("absent") == true)
  }

  @Test func `oversized frame selects bounded fallback even with a result`() async throws {
    var row = LaunchStage.minimalRow()
    row.output = .streamJSONResult
    let text = String(repeating: "x", count: 70000) + "\n"
      + #"{"type":"result","is_error":false,"subtype":"success","result":"answer"}"#
    let stage = try ParityStage(row: row, events: [
      .output(.stdout, Data(text.utf8)),
      .exited(0),
    ])
    let ending = try await stage.run()
    #expect(await stage.output.read(.stdout, of: stage.id).bytes == Data(
      repeating: 120,
      count: 65536,
    ))
    #expect(ending.reason?.contains("oversized") == true)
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
  func `malformed structured output is retained and absence named`(mode: OutputMode) async throws {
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
    ).bytes == Data("{malformed protocol".utf8))
  }
}

private extension ConfiguredOutputIsExtractedTests {
  func codexTranscript(noise: Bool) -> String {
    let prefix = """
    {"type":"thread.started","thread_id":"01a0850f-f3d5-7ce1-bc21-d000b870ebbc"}
    {"type":"turn.started"}
    """
    let extra = """
    {"type":"item.completed","item":{"type":"agent_message","text":"earlier"}}
    {"type":"item.completed","item":{"type":"reasoning","text":"private reasoning"}}
    {"type":"item.completed","item":{"type":"command_execution","text":"tool noise"}}
    """
    let final = """
    {"type":"item.completed","item":{"id":"item_0","type":"agent_message","text":"PONG"}}
    """
      + "\n" + #"{"type":"turn.completed","usage":{"input_tokens":15432,"#
      + #""cached_input_tokens":12160,"#
      + #""cache_write_input_tokens":0,"output_tokens":6,"reasoning_output_tokens":0}}"#
    return prefix + "\n" + (noise ? extra + "\n" : "") + final + "\n"
  }
}

//: @use-case:end workers.parity.configured_output_is_extracted
