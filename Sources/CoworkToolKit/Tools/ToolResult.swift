import CoworkFailures

/// Text and structured content are views of one bounded answer.
public struct ToolResult: Sendable {
  private static let exactFields = [
    "task-display",
    "task-info",
    "next",
    "next-for",
    "answer-rest",
    // @use-case:tools.child.a-parent-reads-a-long-question-whole#rest-is-exact
    "question-rest",
    // @use-case:end tools.child.a-parent-reads-a-long-question-whole#rest-is-exact
  ]
  public let value: JSON
  /// The answer BEFORE rendering, kept so a later composition step can add to it
  /// and render ONCE.
  ///
  /// A stage that reached for `value["structuredContent"]` and fed it back
  /// through this initialiser rendered every string a second time: the
  /// renderer's own bidi frame came back as `\u{2068}` and a caller's backslash
  /// doubled. Rendering is not idempotent and cannot be made so without a
  /// non-injective grammar, so what a composer works on is the raw fields.
  package let fields: JSON
  /// The exact value a caller explicitly asked for, carried beside the rendered
  /// answer so a composition step cannot silently drop it.
  package let payloadKey: String?
  package let payload: String?

  public init(fields: JSON) {
    self.init(fields: fields, payloadKey: nil, payload: nil)
  }

  package init(fields: JSON, payloadKey: String?, payload: String?) {
    self.fields = fields
    self.payloadKey = payloadKey
    self.payload = payload
    var bounded = Excerpt.bound(fields)
    if fields["contract-version"] == "cowork/2", var object = bounded.object {
      for key in Self.exactFields {
        if let value = fields.object?[key] {
          // Exact means the WHOLE value travels, never that it travels raw.
          object[key] = Excerpt.exact(value)
        }
      }
      bounded = .object(object)
    }
    if let payloadKey, let payload, var object = bounded.object {
      object[payloadKey] = .string(payload)
      bounded = .object(object)
    }
    let candidate: JSON = [
      "content": [["type": "text", "text": .string(Self.text(bounded))]],
      "structuredContent": bounded,
      "isError": false,
    ]
    if let size = try? candidate.bytes().count, size <= 4 * 1024 * 1024 - 1024 {
      value = candidate
    } else {
      value = ToolResult(said: SaidFailure(word: .fault("answer.too_large"), id: nil)).value
    }
  }

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#renderer
  /// A failure as the client reads it: whose it is, its word, and the id it is
  /// about. It takes nothing that can hold text, so it has nothing to leak.
  public init(said: SaidFailure) {
    value = [
      "content": [[
        "type": "text",
        "text": .string(said.spoken),
      ]],
      "isError": true,
    ]
    fields = .null
    payloadKey = nil
    payload = nil
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#renderer

  /// A refusal that says a typed word, then the sentence after it when there
  /// is one. The word is fixed text, so only the sentence is bounded: what
  /// the caller sent and is echoed back never pushes the word out.
  package init(failure word: FailureWord, message: String? = nil) {
    value = [
      "content": [[
        "type": "text",
        "text": .string("\(word.kind.rawValue): " + Self.worded(word, message.map(Excerpt.of))),
      ]],
      "isError": true,
    ]
    // A refusal has no fields to compose onto, and saying so keeps a composer
    // from mistaking one for an answer.
    fields = .null
    payloadKey = nil
    payload = nil
  }

  /// A refusal whose whole point is what it CARRIES — a field-by-field diff, an
  /// acknowledgement token nobody could construct from a fragment.
  ///
  /// One excerpt over the whole answer would clip it at 256 bytes and leave the
  /// caller a question they cannot ask. So the bound is per line, and the number
  /// of lines is bounded too: a refusal is still an answer, not a channel for an
  /// unbounded configuration to arrive down.
  package init(failure word: FailureWord, lines: [String]) {
    let shown = lines.prefix(Self.refusalLines).map(Excerpt.of)
    let remainder = lines.count - shown.count
    let rest = Array(shown.dropFirst()) + (remainder > 0 ? ["…and \(remainder) further lines"] : [])
    let text = ([Self.worded(word, shown.first)] + rest).joined(separator: "\n")
    value = [
      "content": [["type": "text", "text": .string("\(word.kind.rawValue): \(text)")]],
      "isError": true,
    ]
    fields = .null
    payloadKey = nil
    payload = nil
  }

  private static let refusalLines = 128

  private static func worded(_ word: FailureWord, _ sentence: String?) -> String {
    sentence.map { word.text + ": " + $0 } ?? word.text
  }

  /// The text view of an answer already rendered.
  ///
  /// It escapes NOTHING of its own. A second grammar beside `HostileScalars` is
  /// how a character slips between two spellings — the earlier one here was
  /// non-injective (a real ESC and the six characters a caller could type both
  /// arrived as `\u{1b}`) and blind to the bidi and default-ignorable families.
  /// Every string reaching here has been through `Excerpt`, which is the one
  /// place a scalar is judged.
  private static func text(_ value: JSON) -> String {
    switch value {
    case let .object(fields): fields.keys.sorted().map { "\($0): \(text(fields[$0] ?? .null))" }
      .joined(separator: "\n")
    case let .array(items): items.map(text).joined(separator: "\n\n")
    case let .string(word), let .display(word): word
    case let .integer(count): String(count)
    case let .number(count): String(count)
    case let .bool(flag): String(flag)
    case .null: "null"
    }
  }

  /// A rendered answer's structured content serialised as JSON with sorted
  /// keys: the text view MCP asks for beside structured content, for an answer
  /// whose text must be the same document as its structure.
  ///
  /// It escapes nothing either: every string in `value` has been through
  /// `Excerpt`, and the encoding only quotes, so a value can never close its
  /// own string.
  package static func json(_ value: JSON) -> String {
    (try? value.bytes()).map { String(decoding: $0, as: UTF8.self) } ?? ""
  }
}
