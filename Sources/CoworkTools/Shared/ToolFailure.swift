struct ToolFailure: Error {
  var kind = "refused"
  let message: String
  var result: ToolResult {
    ToolResult(failure: kind, message: message)
  }
}
