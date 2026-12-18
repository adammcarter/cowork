import CoworkConfig
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.parity.a-step-stream-answers-with-its-final-step-text")
struct AStepStreamAnswersWithItsFinalStepTextTests {
  // @use-case:workers.parity.a-step-stream-answers-with-its-final-step-text#unit-tests.a-captured-one-step-run-answers-with-its-text
  /// A real opencode `run --format json` that answered in one step: the
  /// answer is that step's text, however the bytes were split on the way in.
  @Test
  func `a captured one-step run answers with its text`() async throws {
    let bytes = try Self.fixture("opencode-steps-pong")

    for split in 0 ... bytes.count {
      let parser = parsed(
        bytes.prefix(split),
        bytes.dropFirst(split),
      )
      #expect(parser.answer == "PONG", "split at \(split)")
      #expect(parser.diagnostics.isEmpty, "split at \(split)")
    }

    var row = LaunchStage.minimalRow()
    row.output = .streamJSONSteps
    row.continuationField = "sessionID"
    let stage = try ParityStage(
      row: row,
      events: [.output(.stdout, bytes), .exited(0)],
    )

    let ending = try await stage.run()

    #expect(ending.state == .succeeded)
    #expect(ending.answer == "PONG")
    #expect(ending.reason == nil)
    #expect(await stage.output.read(.stdout, of: stage.id).bytes == bytes)
    #expect(await stage.records.read(stage.id)?.continuation == "ses_d75d98cb8ffewzp7IBWOUvSUOZ")
  }

  // @use-case:end workers.parity.a-step-stream-answers-with-its-final-step-text#unit-tests.a-captured-one-step-run-answers-with-its-text

  // @use-case:workers.parity.a-step-stream-answers-with-its-final-step-text#unit-tests.a-captured-tool-run-answers-with-the-step-after-the-tool
  /// A real run that read a file in one step (finishing for tool calls) and
  /// answered in the next: only the last step's text is the answer.
  @Test
  func `a captured tool run answers with the step after the tool`() throws {
    let parser = try parsed(Self.fixture("opencode-steps-tool"))

    #expect(parser.answer == #"The secret word in note.txt is "heliotrope"."#)
  }

  // @use-case:end workers.parity.a-step-stream-answers-with-its-final-step-text#unit-tests.a-captured-tool-run-answers-with-the-step-after-the-tool

  // @use-case:workers.parity.a-step-stream-answers-with-its-final-step-text#unit-tests.a-stream-with-no-final-text-has-no-answer
  /// Every way the final text can be missing leaves the answer absent and
  /// named, and never lets an earlier step's text stand in for it.
  @Test(arguments: Missing.allCases)
  func `a stream with no final text has no answer`(_ missing: Missing) async throws {
    let bytes = try missing.stream(from: Self.fixture)
    let parser = parsed(bytes)

    #expect(parser.answer == nil)
    #expect(parser.diagnostics == ["stream.result.absent"])

    var row = LaunchStage.minimalRow()
    row.output = .streamJSONSteps
    let stage = try ParityStage(
      row: row,
      events: [.output(.stdout, bytes), .exited(missing == .declaredError ? 1 : 0)],
    )

    let ending = try await stage.run()

    #expect(ending.answer == nil)
    #expect(ending.reason?.contains("stream.result.absent") == true)
    #expect(await stage.output.read(.stdout, of: stage.id).bytes == bytes)
  }

  // @use-case:end workers.parity.a-step-stream-answers-with-its-final-step-text#unit-tests.a-stream-with-no-final-text-has-no-answer

  // @use-case:workers.parity.a-step-stream-answers-with-its-final-step-text#unit-tests.several-text-frames-of-the-final-message-join-in-order
  /// opencode writes each text part as it ends, and after the session goes
  /// idle writes whatever it had not printed yet, so a late frame can land
  /// after its step_finish. The frames join one per line, as opencode's own
  /// plain output shows them; an empty frame adds no line. Text written in the
  /// tool step is not the answer.
  @Test
  func `several text frames of the final message join in order`() {
    let stream = lines(
      start("m1"),
      text("m1", "Checking the note now."),
      finish("m1", reason: "tool-calls"),
      start("m2"),
      text("m2", "Checking."),
      text("m2", ""),
      text("m2", "Done."),
      finish("m2", reason: "stop"),
      text("m2", "Late."),
    )

    let parser = parsed(stream)

    #expect(parser.answer == "Checking.\nDone.\nLate.")
  }

  // @use-case:end workers.parity.a-step-stream-answers-with-its-final-step-text#unit-tests.several-text-frames-of-the-final-message-join-in-order

  // @use-case:workers.parity.a-step-stream-answers-with-its-final-step-text#unit-tests.an-unreadable-frame-in-the-final-step-leaves-the-answer-absent
  /// A frame too large to parse inside the final step could have been part of
  /// the answer, so the answer is absent rather than partial. One in an
  /// earlier step — a large tool result — costs the answer nothing.
  @Test(arguments: [true, false])
  func `an unreadable frame in the final step leaves the answer absent`(
    isInFinalStep: Bool,
  ) {
    let oversized = Data(
      (#"{"type":"tool_use","part":{"output":""# + String(repeating: "x", count: 70000) + "\"}}\n")
        .utf8,
    )
    let before = lines(start("m1"), finish("m1", reason: "tool-calls"), start("m2"))
    let after = lines(text("m2", "done"), finish("m2", reason: "stop"))
    let stream = isInFinalStep
      ? before + oversized + after
      : lines(start("m1")) + oversized + lines(finish("m1", reason: "tool-calls"), start("m2"))
      + after

    let parser = parsed(stream)

    #expect(parser.answer == (isInFinalStep ? nil : "done"))
    #expect(parser.diagnostics.contains("stream.frame.oversized"))
  }

  // @use-case:end workers.parity.a-step-stream-answers-with-its-final-step-text#unit-tests.an-unreadable-frame-in-the-final-step-leaves-the-answer-absent

  // @use-case:workers.parity.a-step-stream-answers-with-its-final-step-text#unit-tests.empty-and-unicode-text-are-kept-exactly
  @Test(arguments: ["", "雪", "line\n", "  padded  "])
  func `empty and unicode text are kept exactly`(_ answer: String) {
    let parser = parsed(lines(start("m1"), text("m1", answer), finish("m1", reason: "stop")))

    #expect(parser.answer == answer)
  }

  // @use-case:end workers.parity.a-step-stream-answers-with-its-final-step-text#unit-tests.empty-and-unicode-text-are-kept-exactly
}

extension AStepStreamAnswersWithItsFinalStepTextTests {
  enum Missing: CaseIterable, Sendable {
    case lastStepCalledTools
    case lastStepSpokeThenCalledTools
    case cutMidStep
    case cutAfterAnswerWhileNextStepRuns
    case declaredError
    case answerThenError
    case noStepFinished
    case empty

    func stream(from fixture: (String) throws -> Data) throws -> Data {
      let frames = try fixture("opencode-steps-tool").split(separator: 10)
      let firstLines = { (count: Int) in
        Data(frames.prefix(count).flatMap { $0 + [10] })
      }
      switch self {
      case .lastStepCalledTools:
        return firstLines(3)
      case .lastStepSpokeThenCalledTools:
        let spoke: [String] = [
          #"{"type":"step_start","part":{"messageID":"m1","type":"step-start"}}"#,
          #"{"type":"text","part":{"messageID":"m1","type":"text","text":"Checking."}}"#,
          #"{"type":"step_finish","part":{"messageID":"m1","type":"step-finish","#
            + #""reason":"tool-calls"}}"#,
        ]
        return Data(spoke.map { $0 + "\n" }.joined().utf8)
      case .cutMidStep:
        return firstLines(5)
      case .cutAfterAnswerWhileNextStepRuns:
        return try fixture("opencode-steps-pong")
          + Data(#"{"type":"step_start","part":{"messageID":"m9","type":"step-start"}}"#.utf8)
      case .declaredError:
        return try fixture("opencode-steps-error")
      case .answerThenError:
        return try fixture("opencode-steps-pong")
          + Data(#"{"type":"error","error":{"type":"unknown","message":"Session failed"}}"#.utf8)
      case .noStepFinished:
        return firstLines(1)
      case .empty:
        return Data()
      }
    }
  }
}

private extension AStepStreamAnswersWithItsFinalStepTextTests {
  static func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(
      forResource: name,
      withExtension: "jsonl",
      subdirectory: "Fixtures/Streams",
    ))
    return try Data(contentsOf: url)
  }

  func parsed(_ chunks: Data...) -> any StreamParsing {
    var parser: any StreamParsing = StreamParser(
      mode: .streamJSONSteps,
      field: "sessionID",
    )
    for chunk in chunks {
      parser.consume(chunk)
    }
    parser.finish()
    return parser
  }

  func lines(_ frames: String...) -> Data {
    Data(frames.map { $0 + "\n" }.joined().utf8)
  }

  func start(_ message: String) -> String {
    #"{"type":"step_start","sessionID":"s","part":{"messageID":""# + message
      + #"","type":"step-start"}}"#
  }

  func text(
    _ message: String,
    _ text: String,
  ) -> String {
    let encoded = String(
      decoding: (try? JSONSerialization.data(
        withJSONObject: text,
        options: .fragmentsAllowed,
      )) ?? Data(),
      as: UTF8.self,
    )
    return #"{"type":"text","sessionID":"s","part":{"messageID":""# + message
      + #"","type":"text","text":"# + encoded + "}}"
  }

  func finish(
    _ message: String,
    reason: String,
  ) -> String {
    #"{"type":"step_finish","sessionID":"s","part":{"messageID":""# + message
      + #"","type":"step-finish","reason":""# + reason + #""}}"#
  }
}
