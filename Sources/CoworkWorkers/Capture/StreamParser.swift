import CoworkConfig
import CoworkTransport
import Foundation

/// One bounded frame at a time; oversize drops the entire frame, including its later tail.
/// Unknown event grammars retain raw fallback with stream.result.absent in structured mode.
/// A step ending is not a proven turn ending; raw mode still captures the configured handle.
struct StreamParser: StreamParsing {
  static let frameBound = 64 * 1024
  static let continuationBound = 4096
  private let mode: OutputMode
  private let sessionProtocol: SessionProtocol?
  private(set) var boundaries = 0
  private let field: String?
  private var itemTurn = StreamItemTurn()
  private var stepTurn = StreamStepTurn()
  private var denied = StreamDenials()
  private var pending = Data()
  private var abandoning = false
  private var document = Data()
  private var documentOversized = false
  private(set) var result: StreamResult?
  private(set) var continuation: String?
  private(set) var answer: String?
  private(set) var diagnostics: [String] = []

  init(
    mode: OutputMode,
    field: String?,
    sessionProtocol: SessionProtocol? = nil,
  ) {
    self.sessionProtocol = sessionProtocol
    self.mode = mode
    self.field = field
  }

  mutating func takeDenials() -> [StreamDenial] {
    denied.take()
  }

  mutating func consume(_ bytes: Data) {
    if mode == .jsonField, !documentOversized {
      if document.count + bytes.count <= Self.frameBound {
        document.append(bytes)
      } else {
        document.removeAll(keepingCapacity: true)
        documentOversized = true
        note("output.json_field.oversized")
      }
    }
    var rest = bytes[...]
    while let newline = rest.firstIndex(of: 10) {
      append(rest[..<newline])
      if !abandoning {
        judge(pending)
      }
      pending.removeAll(keepingCapacity: true)
      abandoning = false
      rest = rest[rest.index(after: newline)...]
    }
    append(rest)
  }

  mutating func finish() {
    if !abandoning {
      judge(pending)
    }
    pending.removeAll(keepingCapacity: true)
    if mode == .jsonField {
      if !documentOversized, let object = object(document) {
        answer = object["result"] as? String
        rememberContinuation(object)
      }
      if answer == nil {
        note("output.json_field.result.absent")
      }
      document.removeAll(keepingCapacity: true)
    } else if mode == .streamJSONResult {
      answer = result?.answer
      if answer == nil {
        note("stream.result.absent")
      }
    } else if mode == .streamJSONSteps {
      // @use-case:workers.parity.a-step-stream-answers-with-its-final-step-text#code
      answer = stepTurn.answer
      if answer == nil {
        note("stream.result.absent")
      }
      // @use-case:end workers.parity.a-step-stream-answers-with-its-final-step-text#code
    }
  }

  private mutating func append(_ bytes: Data.SubSequence) {
    guard !abandoning else { return }
    guard pending.count + bytes.count <= Self.frameBound else {
      pending.removeAll(keepingCapacity: true)
      abandoning = true
      stepTurn.skip()
      note("stream.frame.oversized")
      return
    }
    pending.append(bytes)
  }

  private mutating func judge(_ bytes: Data) {
    guard let object = object(bytes) else {
      // A deep frame may have held answer text, as an oversized one may. A line
      // with a NUL byte is not text at all, so it is passed over like any other.
      if !bytes.contains(0), !JSONNesting.isWithinBound(bytes) {
        stepTurn.skip()
      }
      return
    }
    // A new turn invalidates prior result evidence, even if the process exits mid-turn.
    if object["type"] as? String == "turn.started"
      || (object["type"] as? String == "system" && object["subtype"] as? String == "init")
    {
      result = nil
      itemTurn = StreamItemTurn()
    }
    denied.consume(object)
    if mode == .streamJSONSteps {
      stepTurn.consume(object)
    }
    rememberContinuation(object)
    if let sessionProtocol, StreamTurnBoundary.matches(object, protocolName: sessionProtocol) {
      boundaries += 1
    }
    if let verified = StreamResult(object) ?? itemTurn.consume(object) {
      result = verified
    }
  }

  private mutating func rememberContinuation(_ object: [String: Any]) {
    guard let field, !field.isEmpty,
          let value = object[field] as? String, ResumeHandle.isUsable(value),
          value.utf8.count <= Self.continuationBound else { return }
    continuation = value
  }

  private func object(_ bytes: Data) -> [String: Any]? {
    guard JSONNesting.isWithinBound(bytes) else { return nil }
    return (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any]
  }

  private mutating func note(_ value: String) {
    if !diagnostics.contains(value) {
      diagnostics.append(value)
    }
  }
}
