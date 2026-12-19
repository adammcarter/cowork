import CoworkConfig
import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// Anyone watching a dispatch should see what the worker is doing while it does
/// it. The bytes used to be held back on any row that named an extractor, so
/// there was nothing on disk until an answer existed — a long run showed
/// nothing at all, and a run that never produced a parseable answer left almost
/// nothing behind.
@Suite("workers.capture.the-transcript-is-written-as-the-worker-writes-it")
struct TheTranscriptIsWrittenAsTheWorkerWritesItTests {
  // @use-case:workers.capture.the-transcript-is-written-as-the-worker-writes-it#unit-tests.a-chunk-is-in-the-transcript-before-the-next-one-arrives
  /// Every rule, not only raw: the rule decides what the answer is, never
  /// whether the work may be watched.
  @Test(arguments: [OutputMode.raw, .streamJSONResult, .jsonField])
  func `a chunk is in the transcript before the next one arrives`(mode: OutputMode) {
    var capture = WorkerCapture(mode: mode)
    var transcript = Data()

    for chunk in Self.frames {
      transcript.append(capture.consume(Data(chunk.utf8), stream: .stdout))
      #expect(!transcript.isEmpty, "\(mode): nothing written yet")
    }

    #expect(transcript == Data(Self.frames.joined().utf8))
  }

  // @use-case:end workers.capture.the-transcript-is-written-as-the-worker-writes-it#unit-tests.a-chunk-is-in-the-transcript-before-the-next-one-arrives

  // @use-case:workers.capture.the-transcript-is-written-as-the-worker-writes-it#unit-tests.a-stream-with-no-parseable-answer-still-leaves-its-transcript
  @Test(arguments: [OutputMode.streamJSONResult, .jsonField])
  func `a stream with no parseable answer still leaves its transcript`(mode: OutputMode) {
    var capture = WorkerCapture(mode: mode)
    let noise = "not a frame at all\nnor is this\n"

    let written = capture.consume(Data(noise.utf8), stream: .stdout)

    #expect(written == Data(noise.utf8))
    #expect(capture.judge(Ending(state: .succeeded, at: Date())).answer == nil)
  }

  // @use-case:end workers.capture.the-transcript-is-written-as-the-worker-writes-it#unit-tests.a-stream-with-no-parseable-answer-still-leaves-its-transcript

  // @use-case:workers.capture.the-transcript-is-written-as-the-worker-writes-it#unit-tests.the-extracted-answer-is-not-appended-on-top-of-the-bytes-it-came-from
  /// The answer is taken out of the bytes, so writing it again would put it in
  /// the transcript twice — once in the frame it came from, once on its own.
  @Test func `the extracted answer is not appended on top of the bytes it came from`() {
    var capture = WorkerCapture(mode: .streamJSONResult)
    let frame = #"{"type":"result","is_error":false,"subtype":"success","result":"ANSWER"}"#

    let written = capture.consume(Data(frame.utf8), stream: .stdout)
    // Run finishes the capture and then judges it, so the parser has seen the
    // last line by the time an answer is asked for.
    let final = capture.finish()[.stdout] ?? Data()
    let ending = capture.judge(Ending(state: .succeeded, at: Date()))

    #expect(written == Data(frame.utf8))
    #expect(ending.answer == "ANSWER")
    #expect(final.isEmpty, "the answer was written a second time at the ending")
  }

  // @use-case:end workers.capture.the-transcript-is-written-as-the-worker-writes-it#unit-tests.the-extracted-answer-is-not-appended-on-top-of-the-bytes-it-came-from

  // @use-case:workers.capture.the-transcript-is-written-as-the-worker-writes-it#unit-tests.a-partial-secret-prefix-held-at-the-ending-reaches-the-transcript
  /// The redactor buffers a partial secret prefix while it waits to see whether
  /// the next bytes complete it. At the end there are no next bytes, and what
  /// it is holding is ordinary output.
  @Test func `a partial secret prefix held at the ending reaches the transcript`() {
    let secret = "credential-abcdefghijklmnop"
    var capture = WorkerCapture(mode: .streamJSONResult, secrets: [secret])
    let tail = String(secret.prefix(8))

    var transcript = capture.consume(Data("plain \(tail)".utf8), stream: .stdout)
    transcript.append(capture.finish()[.stdout] ?? Data())

    #expect(String(decoding: transcript, as: UTF8.self) == "plain \(tail)")
  }

  // @use-case:end workers.capture.the-transcript-is-written-as-the-worker-writes-it#unit-tests.a-partial-secret-prefix-held-at-the-ending-reaches-the-transcript

  // @use-case:workers.capture.the-transcript-is-written-as-the-worker-writes-it#unit-tests.many-chunks-all-arrive-in-order-before-the-ending
  @Test func `many chunks all arrive, in order, before the ending`() {
    var capture = WorkerCapture(mode: .streamJSONResult)
    var transcript = Data()
    var expected = Data()

    for index in 0 ..< 500 {
      let chunk = Data("chunk-\(index)\n".utf8)
      expected.append(chunk)
      transcript.append(capture.consume(chunk, stream: .stdout))
      #expect(transcript == expected, "diverged at \(index)")
    }
  }
  // @use-case:end workers.capture.the-transcript-is-written-as-the-worker-writes-it#unit-tests.many-chunks-all-arrive-in-order-before-the-ending
}

private extension TheTranscriptIsWrittenAsTheWorkerWritesItTests {
  static let frames = [
    "{\"type\":\"progress\",\"n\":1}\n",
    "{\"type\":\"progress\",\"n\":2}\n",
    #"{"type":"result","is_error":false,"subtype":"success","result":"done"}"# + "\n",
  ]
}
