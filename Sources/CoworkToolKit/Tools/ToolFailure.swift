import CoworkFailures

// @use-case:tools.rendering.a-tool-refusal-says-a-typed-word#typed-tool-failure
/// A tool's refusal of its call: the typed word of the failure that owns it,
/// and the sentence that says what to send instead. There is no way to give it
/// a word as text, and no way to give it a sentence without a word.
package struct ToolFailure: Error {
  package let word: FailureWord
  package let sentence: String?

  /// A refusal the tools themselves own.
  package init(_ refusal: ToolRefusal, _ sentence: String? = nil) {
    self.init(owner: refusal, sentence)
  }

  /// A refusal whose word another failure type owns, said as that type says it.
  package init(owner failure: some FailureNaming, _ sentence: String? = nil) {
    word = failure.word
    self.sentence = sentence
  }

  package var result: ToolResult {
    ToolResult(failure: word, message: sentence)
  }

  /// The refusal with `lines` said after it, each bounded on its own.
  package func result(adding lines: [String]) -> ToolResult {
    ToolResult(failure: word, lines: sentence.map { [$0] + lines } ?? lines)
  }
}

// @use-case:end tools.rendering.a-tool-refusal-says-a-typed-word#typed-tool-failure
