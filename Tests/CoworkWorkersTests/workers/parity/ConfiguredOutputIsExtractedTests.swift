import CoworkConfig
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.parity.configured-output-is-extracted")
struct ConfiguredOutputIsExtractedTests {
  // @use-case:workers.parity.configured-output-is-extracted#unit-tests.a-turn-s-own-bytes-are-the-transcript-and-the-answer-is-not-repeated
  /// Each turn's frames reach the transcript as the turn writes them, and the
  /// answer the parser took out of them is not written again on top.
  @Test(arguments: [
    "",
    "雪",
    "line\n",
  ])
  func `a turn's own bytes are the transcript, and the answer is not repeated`(
    _ answer: String,
  ) throws {
    var capture = WorkerCapture(mode: .streamJSONResult, sessionProtocol: .streamJSON)
    var transcript = Data()
    var frames = Data()
    for _ in 1 ... 3 {
      let frame = try JSONSerialization.data(withJSONObject: [
        "type": "result",
        "subtype": "success",
        "is_error": false,
        "result": answer,
      ]) + Data([10])
      frames.append(frame)

      transcript.append(capture.consume(frame, stream: .stdout))
      #expect(transcript == frames)

      capture.beginTurn()
    }
  }

  // @use-case:end workers.parity.configured-output-is-extracted#unit-tests.a-turn-s-own-bytes-are-the-transcript-and-the-answer-is-not-repeated

  // @use-case:workers.parity.configured-output-is-extracted#unit-tests.documented-backend-transcript-extraction-and-boundaries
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
    let ending = try await stage.run()
    #expect(ending.state == .succeeded)
    // Every backend's transcript is its own bytes. Only the answer differs:
    // opencode declares none for cowork to extract, so its row is raw.
    #expect(await stage.output.read(.stdout, of: stage.id).bytes == bytes)
    #expect(ending.answer == (backend == "opencode" ? nil : "Answer 雪"))
    #expect(await stage.records.read(stage.id)?.continuation == backend + "-thread")
  }

  // @use-case:end workers.parity.configured-output-is-extracted#unit-tests.documented-backend-transcript-extraction-and-boundaries

  // @use-case:workers.parity.configured-output-is-extracted#unit-tests.an-unfinished-next-turn-cannot-publish-the-previous-result
  @Test func `an unfinished next turn cannot publish the previous result`() {
    for start in ["{\"type\":\"turn.started\"}", "{\"type\":\"system\",\"subtype\":\"init\"}"] {
      var parser: any StreamParsing = StreamParser(mode: .streamJSONResult, field: "thread_id")
      parser.consume(Data((codexTranscript(noise: false) + start + "\n").utf8))
      parser.finish()
      #expect(parser.answer == nil)
      #expect(parser.diagnostics.contains("stream.result.absent"))
    }
  }

  // @use-case:end workers.parity.configured-output-is-extracted#unit-tests.an-unfinished-next-turn-cannot-publish-the-previous-result

  // @use-case:workers.parity.configured-output-is-extracted#unit-tests.codex-transcript-survives-every-byte-split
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

  // @use-case:end workers.parity.configured-output-is-extracted#unit-tests.codex-transcript-survives-every-byte-split

  // @use-case:workers.parity.configured-output-is-extracted#unit-tests.incomplete-codex-turn-retains-fallback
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

  // @use-case:end workers.parity.configured-output-is-extracted#unit-tests.incomplete-codex-turn-retains-fallback

  // @use-case:workers.parity.configured-output-is-extracted#unit-tests.codex-transcript-extracts-final-text-and-continuation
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
    // The answer is picked out of the transcript; the transcript still holds
    // every frame it was picked out of.
    #expect(ending.answer == "PONG")
    #expect(await stage.output.read(.stdout, of: stage.id).bytes == Data(text.utf8))
    #expect(await stage.records.read(stage.id)?.continuation ==
      "01a0850f-f3d5-7ce1-bc21-d000b870ebbc")
  }

  // @use-case:end workers.parity.configured-output-is-extracted#unit-tests.codex-transcript-extracts-final-text-and-continuation

  // @use-case:workers.parity.configured-output-is-extracted#unit-tests.codex-failed-turn-extracts-the-error
  @Test func `codex failed turn extracts the error`() async throws {
    var row = LaunchStage.minimalRow()
    row.output = .streamJSONResult
    let frame = #"{"type":"turn.failed","error":{"message":"rate limited"}}"#
    let stage = try ParityStage(row: row, events: [
      .output(.stdout, Data(frame.utf8)),
      .exited(0),
    ])
    let ending = try await stage.run()
    #expect(ending.state == .succeeded)
    #expect(ending.answer == "rate limited")
    #expect(await stage.output.read(.stdout, of: stage.id).bytes == Data(frame.utf8))
  }

  // @use-case:end workers.parity.configured-output-is-extracted#unit-tests.codex-failed-turn-extracts-the-error

  // @use-case:workers.parity.configured-output-is-extracted#unit-tests.the-answer-is-taken-from-the-protocol-frames-not-put-in-place-of-them
  @Test(arguments: [OutputMode.streamJSONResult, .jsonField])
  func `the answer is taken from the protocol frames, not put in place of them`(
    mode: OutputMode,
  ) async throws {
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
    let ending = try await stage.run()
    #expect(ending.answer == "hello\n世界")
    #expect(await stage.output.read(
      .stdout,
      of: stage.id,
    ).bytes == Data(text.utf8))
    #expect(await stage.output.read(
      .stderr,
      of: stage.id,
    ).bytes == Data("diagnostic".utf8))
  }

  // @use-case:end workers.parity.configured-output-is-extracted#unit-tests.the-answer-is-taken-from-the-protocol-frames-not-put-in-place-of-them

  // @use-case:workers.parity.configured-output-is-extracted#unit-tests.foreign-frames-retain-redacted-fallback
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

  // @use-case:end workers.parity.configured-output-is-extracted#unit-tests.foreign-frames-retain-redacted-fallback

  // @use-case:workers.parity.configured-output-is-extracted#unit-tests.an-oversized-frame-is-named-and-the-transcript-keeps-every-byte-of-it
  @Test func `an oversized frame is named, and the transcript keeps every byte of it`()
    async throws
  {
    var row = LaunchStage.minimalRow()
    row.output = .streamJSONResult
    let text = String(repeating: "x", count: 70000) + "\n"
      + #"{"type":"result","is_error":false,"subtype":"success","result":"answer"}"#
    let stage = try ParityStage(row: row, events: [
      .output(.stdout, Data(text.utf8)),
      .exited(0),
    ])
    let ending = try await stage.run()
    // The parser refuses the oversized frame and says so. The transcript is
    // not the parser's opinion of the stream, so it keeps what arrived —
    // there is no truncated fallback to fall back TO any more.
    #expect(ending.reason?.contains("oversized") == true)
    #expect(await stage.output.read(.stdout, of: stage.id).bytes == Data(text.utf8))
  }

  // @use-case:end workers.parity.configured-output-is-extracted#unit-tests.an-oversized-frame-is-named-and-the-transcript-keeps-every-byte-of-it

  // @use-case:workers.parity.configured-output-is-extracted#unit-tests.last-verified-error-result-supplies-errors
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
    let ending = try await stage.run()
    #expect(ending.answer == "one\ntwo")
    #expect(await stage.output.read(.stdout, of: stage.id).bytes == Data(text.utf8))
  }

  // @use-case:end workers.parity.configured-output-is-extracted#unit-tests.last-verified-error-result-supplies-errors

  // @use-case:workers.parity.configured-output-is-extracted#unit-tests.decoded-escaped-credential-is-redacted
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
    let ending = try await stage.run()
    // The answer is decoded before it is redacted, so an escape cannot carry a
    // credential past the redactor into the field a caller reads.
    #expect(ending.answer == "[cowork-redacted-credential]")

    let transcript = await String(
      decoding: stage.output.read(.stdout, of: stage.id).bytes, as: UTF8.self,
    )
    // Pinned because it is true, not because it is wanted. Redaction is a
    // literal byte comparison, and `a` is not the bytes of `a`, so a
    // credential a worker chose to escape survives in the transcript. A
    // kernel-written transcript has always had this, redacted at seal on the
    // same comparison; what changed is that every path keeps a transcript now,
    // so every path carries it. Decoding arbitrary worker output to hunt for
    // escaped secrets is the fix, and it is not a release-day change.
    let escaped = try "credential-" + String(#require(UnicodeScalar(92))) + "u0061bcdefghijklmnop"
    #expect(transcript.contains(escaped))
    // The plain spelling is still caught, so the redactor is working on the
    // bytes it can actually see.
    #expect(!transcript.contains("credential-abcdefghijklmnop"))
  }

  // @use-case:end workers.parity.configured-output-is-extracted#unit-tests.decoded-escaped-credential-is-redacted

  // @use-case:workers.parity.configured-output-is-extracted#unit-tests.a-plain-credential-is-redacted-wherever-it-is-split
  /// The redactor's own guarantee, unescaped: what it can match, it replaces,
  /// wherever in the stream it falls and however the reads are split.
  @Test(arguments: [0, 7, 26, 40])
  func `a plain credential is redacted wherever it is split`(split: Int) async throws {
    var row = LaunchStage.minimalRow()
    row.output = .streamJSONResult
    row.credential = CredentialReference(variable: "WORKER_KEY")
    let secret = "credential-abcdefghijklmnop"
    let text = #"{"type":"result","is_error":false,"subtype":"success","result":"# + "\"" + secret
      + "\"}"
    let bytes = Data(text.utf8)
    let stage = try ParityStage(
      row: row,
      events: [
        .output(.stdout, bytes.prefix(split)),
        .output(.stdout, bytes.dropFirst(split)),
        .exited(0),
      ],
      shell: ["WORKER_KEY": secret],
    )

    _ = try await stage.run()

    let transcript = await String(
      decoding: stage.output.read(.stdout, of: stage.id).bytes, as: UTF8.self,
    )
    #expect(!transcript.contains(secret), "split at \(split)")
    #expect(transcript.contains("[cowork-redacted-credential]"), "split at \(split)")
  }

  // @use-case:end workers.parity.configured-output-is-extracted#unit-tests.a-plain-credential-is-redacted-wherever-it-is-split

  // @use-case:workers.parity.configured-output-is-extracted#unit-tests.malformed-structured-output-is-retained-and-absence-named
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
  // @use-case:end workers.parity.configured-output-is-extracted#unit-tests.malformed-structured-output-is-retained-and-absence-named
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
