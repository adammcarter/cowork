import CoworkContract
import CoworkToolKit

// @use-case:tools.child.a-parent-reads-anything-its-worker-said-whole#worker-text-facts
/// Anything a worker said to its parent, a message or a question, as one item
/// of a list the parent reads: its 1-based number, the ordinary 256-byte echo,
/// and the RAW text's length and whether the echo cut it, measured the way the
/// echo is cut so the facts can never disagree with the text.
///
/// Questions and messages both go through here, so the two can never drift
/// apart in how they are measured.
enum WorkerText {
  static func fields(number: Int, text: String) -> [String: JSON] {
    let measured = RenderedField(text, within: Excerpt.ceiling)
    return [
      "number": .integer(Int64(number)),
      "text": .string(text),
      "text-bytes": .integer(Int64(measured.rawBytes)),
      "text-truncated": .bool(measured.truncated),
    ]
  }

  /// Whether the echo leaves part of `text` out.
  static func isCut(_ text: String) -> Bool {
    RenderedField(text, within: Excerpt.ceiling).truncated
  }
}

// @use-case:end tools.child.a-parent-reads-anything-its-worker-said-whole#worker-text-facts
