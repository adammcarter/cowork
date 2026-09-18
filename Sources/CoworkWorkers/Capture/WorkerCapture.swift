import CoworkConfig
import CoworkRecords
import Foundation

/// Owned by Run. Raw evidence stays private; every published path passes a redactor.
struct WorkerCapture: Sendable {
  private let requiresDeclaration: Bool
  private var declaration: StreamResult?
  private let mode: OutputMode
  private let verdict: VerdictRule
  private let secrets: Set<String>
  private var stdout: any Redacting
  private var stderr: any Redacting
  private let initialParser: (any StreamParsing)?
  private var fallback = Data()
  private var rawRedactor: any Redacting
  private var emittedAnswer = false
  private var publishedAnswer = false
  private var parser: (any StreamParsing)?
  private var finished = false

  init(
    mode: OutputMode = .raw,
    verdict: VerdictRule = .exitCode,
    field: String? = nil,
    secrets: Set<String> = [],
    redactor: (any Redacting)? = nil,
    sessionProtocol: SessionProtocol? = nil,
    requiresDeclaration: Bool = false,
  ) {
    self.requiresDeclaration = requiresDeclaration
    self.mode = mode
    self.verdict = verdict
    self.secrets = secrets
    rawRedactor = credentialRedactor(secrets: secrets)
    stdout = redactor ?? credentialRedactor(secrets: secrets)
    stderr = redactor ?? credentialRedactor(secrets: secrets)
    if mode != .raw || verdict == .declaredResult || field != nil || sessionProtocol != nil {
      parser = StreamParser(
        mode: mode,
        field: field,
        sessionProtocol: sessionProtocol,
      )
    }
    initialParser = parser
  }

  mutating func declare(_ result: SessionTurnResult) {
    declaration = StreamResult(isError: !result.succeeded, answer: result.answer)
  }

  private var result: StreamResult? {
    requiresDeclaration ? declaration : parser?.result
  }

  var boundaries: Int {
    parser?.boundaries ?? 0
  }

  /// What the stream has said it was refused since the last ask. Empty for a
  /// row cowork was never told to parse: an unparsed stream is not evidence of
  /// no denial, and cowork does not invent one from the exit status.
  mutating func takeDenials() -> [StreamDenial] {
    parser?.takeDenials() ?? []
  }

  var continuation: String? {
    guard let value = parser?.continuation else { return nil }
    // A credential echoed as a continuation is not a usable public handle.
    guard !secrets.contains(where: { $0.utf8.count >= 12 && value.contains($0) }) else {
      return nil
    }
    return value
  }

  //: @use-case:workers.capture.the_transcript_is_written_as_the_worker_writes_it#code
  mutating func consume(
    _ data: Data,
    stream: WorkerStream,
  ) -> Data {
    switch stream {
    case .stdout:
      parser?.consume(data)
      if mode == .raw {
        return stdout.consume(data)
      }
      // The transcript is what the worker wrote, as it writes it, whatever the
      // row's output rule says. The rule decides what the ANSWER is — the
      // parser above is still pulling it out — not whether anyone may watch
      // the work happen. Holding these bytes back until the answer existed
      // meant a monitor saw nothing for the whole of a long run, and a
      // dispatch that ended without a parseable answer left nothing behind at
      // all beyond a truncated fallback.
      let bytes = rawRedactor.consume(data)
      retainFallback(bytes)
      return bytes
    case .stderr:
      return stderr.consume(data)
    }
    //: @use-case:end workers.capture.the_transcript_is_written_as_the_worker_writes_it#code
  }

  /// A retained process keeps redactor state across turns; a boundary never exposes
  /// a secret prefix or discards bytes buffered behind it.
  /// Nothing: a turn's bytes were written as the turn produced them.
  ///
  /// This used to publish the extracted answer at each boundary, because the
  /// stream itself was being withheld and the boundary was the first moment
  /// there was anything to write. Now that the transcript is live, publishing
  /// here would write the answer a second time, after the bytes it was taken
  /// from. Kept as a seam so the boundary still has somewhere to hang.
  mutating func turnOutput() -> Data {
    guard mode != .raw, !emittedAnswer, result?.answer != nil else { return Data() }
    emittedAnswer = true
    return Data()
  }

  /// Relaunch resets parsers and redactors but keeps the transcript boundary.
  mutating func beginProcess(using fresh: WorkerCapture) {
    let published = publishedAnswer
    self = fresh
    publishedAnswer = published
  }

  private mutating func publish(_ answer: String) -> Data {
    let separator = publishedAnswer ? "\n" : ""
    publishedAnswer = true
    return stdout.consume(Data((separator + answer).utf8))
  }

  mutating func beginTurn() {
    declaration = nil
    fallback.removeAll(keepingCapacity: true)
    parser = initialParser
    emittedAnswer = false
  }

  mutating func finish() -> [WorkerStream: Data] {
    guard !finished else { return [:] }
    finished = true
    parser?.finish()
    // Whatever the redactor was holding back — a partial secret prefix waiting
    // to see whether the next bytes completed it — belongs in the transcript
    // now that there are no next bytes. The stream itself was already written
    // as it arrived, so nothing is published a second time here: the answer
    // the parser extracted is in those bytes, and appending it again would
    // put it in the transcript twice.
    var out = mode == .raw ? Data() : rawRedactor.finish()
    out.append(stdout.finish())
    return [.stdout: out, .stderr: stderr.finish()]
  }

  private var needsFallback: Bool {
    if requiresDeclaration {
      return declaration == nil
    }
    return parser?
      .answer == nil || (parser?.diagnostics.contains { $0.contains("oversized") } ?? false)
  }

  private mutating func retainFallback(_ bytes: Data) {
    fallback.append(bytes.prefix(max(0, 65536 - fallback.count)))
  }

  func judge(_ ending: Ending) -> Ending {
    var reasons = requiresDeclaration ? [] : parser?.diagnostics ?? []
    var state = ending.state
    if verdict == .declaredResult || requiresDeclaration {
      if let result {
        if result.isError {
          state = .failed
        }
        if !result.isError, ending.state != .succeeded {
          reasons.append("stream.result.contradiction")
        }
      } else if !reasons.contains("stream.result.absent") {
        reasons.append(requiresDeclaration ? "session.result.absent" : "stream.result.absent")
        if requiresDeclaration {
          state = .failed
        }
      }
    }
    if let reason = ending.reason {
      reasons.insert(
        reason,
        at: 0,
      )
    }
    return Ending(
      state: state,
      at: ending.at,
      exitStatus: ending.exitStatus,
      reason: reasons.isEmpty ? nil : reasons.joined(separator: "; "),
      answer: extractedAnswer,
    )
  }

  /// The answer an extractor found, redacted, for the record to keep.
  ///
  /// Nothing on a raw row: the transcript is the answer there, and copying it
  /// into the record would store the same bytes twice. Redacted on its way
  /// out because a JSON escape can hide a credential the raw stream showed
  /// plainly, and this string is published beside the state.
  private var extractedAnswer: String? {
    guard mode != .raw else { return nil }
    guard let answer = requiresDeclaration ? declaration?.answer : parser?.answer else {
      return nil
    }
    var redactor = credentialRedactor(secrets: secrets)
    var bytes = redactor.consume(Data(answer.utf8))
    bytes.append(redactor.finish())
    return String(decoding: bytes, as: UTF8.self)
  }
}
