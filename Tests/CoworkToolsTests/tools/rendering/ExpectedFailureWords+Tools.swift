extension ExpectedFailureWords {
  static let tools: [String: [String: Expected]] = [
    "ToolRefusal": [
      "workspaceUnsupported": refused("workspace.unsupported"),
      "standingEmpty": refused("standing.empty"),
      "standingTooLarge": refused("standing.too-large"),
      "invalidID": refused("dispatch.invalid_id"),
      "cursorInvalid": refused("cursor.invalid"),
    ],
  ]
}
