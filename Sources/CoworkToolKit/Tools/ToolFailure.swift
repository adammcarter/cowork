import CoworkFailures

// @use-case:tools.rendering.a-tool-refusal-says-a-typed-word#typed-tool-failure
/// A tool's own refusal of its arguments: a typed word and the sentence that
/// says what to send instead, or, for a refusal that names no word, the
/// sentence alone. There is no way to give it a word as text.
package struct ToolFailure: Error {
  package let word: FailureWord?
  package let sentence: String?

  package init(_ refusal: ToolRefusal, _ sentence: String? = nil) {
    word = refusal.word
    self.sentence = sentence
  }

  package init(prose: String) {
    word = nil
    sentence = prose
  }

  package var result: ToolResult {
    guard let word else { return ToolResult(refusal: sentence ?? "") }
    return ToolResult(failure: word, message: sentence)
  }

  /// The refusal with `lines` said after it, each bounded on its own.
  package func result(adding lines: [String]) -> ToolResult {
    ToolResult(failure: word, lines: sentence.map { [$0] + lines } ?? lines)
  }
}

// @use-case:end tools.rendering.a-tool-refusal-says-a-typed-word#typed-tool-failure
