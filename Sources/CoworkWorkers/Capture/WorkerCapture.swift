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

  /// What this read is worth keeping, by the channel it belongs on.
  ///
  /// A raw row's stdout IS its answer, so it is kept once, on `stdout`. A row
  /// with an extractor has two different things in one pipe — the answer the
  /// caller asked for, and everything the worker said getting there — and they
  /// go to different channels rather than one of them being thrown away.
  ///
  /// The redacted bytes serve both the transcript and the fallback, from the
  /// same redactor, so a secret split across two reads is caught once and is
  /// absent from both.
  mutating func consume(
    _ data: Data,
    stream: WorkerStream,
  ) -> [WorkerStream: Data] {
    switch stream {
    case .stdout:
      parser?.consume(data)
      if mode == .raw {
        return [.stdout: stdout.consume(data)]
      }
      let redacted = rawRedactor.consume(data)
      retainFallback(redacted)
      return [.transcript: redacted]
    case .stderr:
      return [.stderr: stderr.consume(data)]
    // Never read from a pipe. A transcript is a destination this type chooses,
    // so being handed one as a source is a caller's mistake, not a stream.
    case .transcript:
      return [:]
    }
  }

  /// A retained process keeps redactor state across turns; a boundary never exposes
  /// a secret prefix or discards bytes buffered behind it.
  mutating func turnOutput() -> Data {
    guard mode != .raw, !emittedAnswer, let answer = result?.answer else { return Data() }
    emittedAnswer = true
    return publish(answer)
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
    // Whatever the redactor was still holding back — a trailing line with no
    // newline, or a prefix that might have begun a secret. It ends the
    // transcript as well as the fallback, or a worker's last words are the ones
    // nobody ever sees.
    let held = rawRedactor.finish()
    retainFallback(held)
    var out = Data()
    if mode != .raw, !emittedAnswer, needsFallback {
      out = fallback
    } else if mode != .raw, !emittedAnswer,
              let answer = requiresDeclaration ? declaration?.answer : parser?.answer
    {
      // JSON escapes may hide exact bytes on the wire; redact the decoded answer too.
      out = publish(answer)
    }
    out.append(stdout.finish())
    return [.stdout: out, .stderr: stderr.finish(), .transcript: held]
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
    )
  }
}
