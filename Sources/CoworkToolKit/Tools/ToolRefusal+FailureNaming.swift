import CoworkFailures

// @use-case:tools.rendering.a-tool-refusal-says-a-typed-word#tool-refusal-words
extension ToolRefusal: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .workspaceUnsupported: .refused("workspace.unsupported")
    case .standingEmpty: .refused("standing.empty")
    case .standingTooLarge: .refused("standing.too-large")
    case .invalidID: .refused("dispatch.invalid_id")
    case .cursorInvalid: .refused("cursor.invalid")
    }
  }
}

// @use-case:end tools.rendering.a-tool-refusal-says-a-typed-word#tool-refusal-words
