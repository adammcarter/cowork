package struct ToolFailure: Error {
  package init(kind: String = "refused", message: String) {
    self.kind = kind
    self.message = message
  }

  package var kind = "refused"
  package let message: String
  package var result: ToolResult {
    ToolResult(failure: kind, message: message)
  }
}
