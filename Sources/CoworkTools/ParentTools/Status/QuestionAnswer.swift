import CoworkContract
import CoworkToolKit

// @use-case:tools.child.a-parent-reads-a-long-question-whole#question-facts
/// A worker's question as its parent reads it, in every place it is read: a
/// task's wait, the conversation's open question and its list of questions.
///
/// The text stays the ordinary 256-byte echo, so an answer stays small. Beside
/// it go the RAW text's length and whether the echo cut it, measured the way
/// the echo is cut, so the two facts can never disagree with the text; the
/// whole of a cut question is one call away, named in `question-rest`.
enum QuestionAnswer {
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

  /// The call that answers with the dispatch's open question whole, as the
  /// result's `question` payload.
  static func rest(_ id: DispatchID) -> String {
    StatusProjection.call("dispatch_status", arguments: [
      "id": .string(id.value), "detail": "with_full_question",
    ])
  }
}

// @use-case:end tools.child.a-parent-reads-a-long-question-whole#question-facts
