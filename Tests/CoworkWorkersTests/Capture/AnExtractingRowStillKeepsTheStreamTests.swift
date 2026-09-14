import CoworkConfig
import CoworkRecords
import Foundation
import Testing
@testable import CoworkWorkers

/// A row with an extractor answers with one line and says everything else on
/// the way there. Both are worth keeping, and they are not the same thing.
///
/// Until now the second was thrown away: every byte of a non-raw stdout was
/// parsed for the answer and then dropped, so `stdout.log` did not exist while
/// the worker ran and appeared at the end holding the verdict alone. Measured
/// 2026-09-14 on a shipped claude row — four bytes on disk for an entire
/// dispatch — and it is why anything watching a running worker had nothing to
/// read. The answer is what a caller asked for; the stream is what a person
/// watching wants to see.
struct AnExtractingRowStillKeepsTheStreamTests {
  private let frame = """
  {"type":"assistant","message":{"content":[{"type":"text","text":"Reading the parser"}]}}

  """

  private let result = """
  {"type":"result","subtype":"success","is_error":false,"result":"Fixed three call sites."}

  """

  private func capture(secrets: Set<String> = []) -> WorkerCapture {
    WorkerCapture(mode: .streamJSONResult, secrets: secrets)
  }

  // ── While it runs ────────────────────────────────────────────────────────

  @Test func `what the worker writes is kept as it is written`() {
    var capture = capture()

    let kept = capture.consume(Data(frame.utf8), stream: .stdout)

    #expect(String(data: kept[.transcript] ?? Data(), encoding: .utf8) == frame)
  }

  // The answer channel stays empty until there IS an answer. A caller reading
  // it mid-run is asking what came back, and nothing has.
  @Test func `the answer channel says nothing while the worker is still talking`() {
    var capture = capture()

    let kept = capture.consume(Data(frame.utf8), stream: .stdout)

    #expect(kept[.stdout] == nil || kept[.stdout]?.isEmpty == true)
  }

  // A raw row has no extractor and its stdout IS its answer, so there is no
  // second copy to keep. Two files holding identical bytes would be a bug
  // wearing a feature's clothes.
  @Test func `a row with no extractor keeps one copy, on the answer channel`() {
    var capture = WorkerCapture(mode: .raw)

    let kept = capture.consume(Data("plain output\n".utf8), stream: .stdout)

    #expect(String(data: kept[.stdout] ?? Data(), encoding: .utf8) == "plain output\n")
    #expect(kept[.transcript] == nil || kept[.transcript]?.isEmpty == true)
  }

  @Test func `what a worker writes to its error channel is unchanged`() {
    var capture = capture()

    let kept = capture.consume(Data("warning: slow\n".utf8), stream: .stderr)

    #expect(String(data: kept[.stderr] ?? Data(), encoding: .utf8) == "warning: slow\n")
    #expect(kept[.transcript] == nil || kept[.transcript]?.isEmpty == true)
  }

  // ── When it ends ─────────────────────────────────────────────────────────

  // The regression this change must not cause. Every caller that asks what a
  // dispatch returned reads the answer channel, and it has to hold the answer
  // and nothing else — not the transcript, and not the answer appended to it.
  @Test func `the answer channel ends holding the answer alone`() {
    var capture = capture()
    _ = capture.consume(Data((frame + result).utf8), stream: .stdout)

    let sealed = capture.finish()

    #expect(String(data: sealed[.stdout] ?? Data(), encoding: .utf8) == "Fixed three call sites.")
  }

  @Test func `the stream and the answer are never the same bytes twice`() {
    var capture = capture()
    let kept = capture.consume(Data((frame + result).utf8), stream: .stdout)

    let sealed = capture.finish()
    let transcript = String(data: kept[.transcript] ?? Data(), encoding: .utf8)

    #expect(transcript?.contains("Reading the parser") == true)
    #expect(String(data: sealed[.stdout] ?? Data(), encoding: .utf8)?.contains("assistant") != true)
  }

  // A row whose extractor found nothing falls back to what it captured, and
  // that fallback belongs on the answer channel exactly as before.
  @Test func `a row whose answer never came still falls back to what it saw`() {
    var capture = capture()
    _ = capture.consume(Data(frame.utf8), stream: .stdout)

    let sealed = capture.finish()

    #expect(String(data: sealed[.stdout] ?? Data(), encoding: .utf8)?.contains("assistant") == true)
  }

  // ── Secrets ──────────────────────────────────────────────────────────────

  // The whole reason the stream passes a redactor. A secret split across two
  // reads is invisible to anything looking at one chunk at a time, and the
  // transcript is a file a person opens.
  @Test func `a secret split across two reads never reaches the stream`() {
    var capture = capture(secrets: ["super-secret-token"])

    var kept = ""
    kept += Self.transcript(capture.consume(Data("key is super-sec".utf8), stream: .stdout))
    kept += Self.transcript(capture.consume(Data("ret-token now\n".utf8), stream: .stdout))
    kept += Self.transcript(capture.finish())

    #expect(!kept.contains("super-secret-token"))
    #expect(kept.contains("key is "))
    #expect(kept.contains("now"))
  }

  // A redactor holds back a tail that might yet turn out to be the start of a
  // secret, and lets it go only when the stream ends. Those bytes are the last
  // thing a worker said; dropping them would lose exactly the words a person
  // reads first.
  @Test func `bytes a redactor was still holding are not lost at the end`() {
    var capture = capture(secrets: ["super-secret-token"])

    var kept = Self.transcript(capture.consume(
      Data("tail without a newline".utf8),
      stream: .stdout,
    ))
    kept += Self.transcript(capture.finish())

    #expect(kept == "tail without a newline")
  }

  private static func transcript(_ kept: [WorkerStream: Data]) -> String {
    String(data: kept[.transcript] ?? Data(), encoding: .utf8) ?? ""
  }
}
