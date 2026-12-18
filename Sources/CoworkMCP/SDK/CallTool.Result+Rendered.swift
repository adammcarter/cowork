import CoworkToolKit
internal import MCP

// @use-case:tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#answers
extension CallTool.Result {
  /// A rendered answer, `{content, structuredContent, isError}`, as the SDK
  /// result that carries it. Every string was already escaped and bounded by
  /// the renderer; nothing here renders it again.
  init(rendered value: JSON) {
    let blocks = (value["content"].array ?? []).compactMap(Self.block)
    self.init(
      content: blocks,
      structuredContent: value.object?["structuredContent"].map { Value(json: $0) },
      isError: value["isError"].boolean ?? false,
    )
  }

  /// One rendered content block: text, or a link to a resource cowork serves.
  private static func block(_ block: JSON) -> Tool.Content? {
    switch block["type"].string {
    case "resource_link":
      guard let name = block["name"].string, let uri = block["uri"].string else { return nil }
      return .resourceLink(Resource(
        name: name,
        uri: uri,
        title: block["title"].string,
        description: block["description"].string,
        mimeType: block["mimeType"].string,
      ))
    default:
      guard let text = block["text"].string else { return nil }
      return .text(text)
    }
  }
}

// @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#answers
