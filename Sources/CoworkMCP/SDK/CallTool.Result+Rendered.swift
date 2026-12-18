import CoworkToolKit
internal import MCP

// @use-case:tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#answers
extension CallTool.Result {
  /// A rendered answer, `{content, structuredContent, isError}`, as the SDK
  /// result that carries it. Every string was already escaped and bounded by
  /// the renderer; nothing here renders it again.
  init(rendered value: JSON) {
    let blocks = (value["content"].array ?? []).compactMap { block -> Tool.Content? in
      guard let text = block["text"].string else { return nil }
      return .text(text)
    }
    self.init(
      content: blocks,
      structuredContent: value.object?["structuredContent"].map { Value(json: $0) },
      isError: value["isError"].boolean ?? false,
    )
  }
}

// @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#answers
