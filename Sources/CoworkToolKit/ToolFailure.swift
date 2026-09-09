package struct ToolFailure: Error {
  package init(kind: String = "refused", message: String) {
    self.kind = kind
    self.message = message
  }

  var kind = "refused"
  let message: String
  package var result: ToolResult {
    ToolResult(failure: kind, message: message)
  }
}
