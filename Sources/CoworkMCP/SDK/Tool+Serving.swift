import CoworkToolKit
import Foundation
internal import MCP

// @use-case:tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#catalogue
extension Tool {
  /// The tool a handler declares, read from the schema it already publishes,
  /// so `tools/list` shows exactly what the hand-rolled server shows.
  ///
  /// A schema the SDK cannot read still serves its handler, under its name
  /// and its input schema, rather than dropping the tool from the list.
  init(serving handler: any ToolHandling) {
    if let bytes = try? handler.schema.bytes(),
       let declared = try? JSONDecoder().decode(Tool.self, from: Data(bytes)),
       declared.name == handler.name
    {
      self = declared
      return
    }
    self.init(
      name: handler.name,
      inputSchema: Value(json: handler.schema["inputSchema"]),
    )
  }
}

// @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#catalogue
