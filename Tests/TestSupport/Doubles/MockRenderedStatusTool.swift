import CoworkToolKit
import CoworkTools

public struct MockRenderedStatusTool: ToolHandling {
  public init() {}
  public let name = "status"
  public var schema: JSON {
    ["name": "status", "inputSchema": ["type": "object"]]
  }

  public func call(arguments: JSON) -> ToolResult {
    ToolResult(fields: ["id": .string(ToolsRig.id), "conversation": ["observed-messages": 2]])
  }
}
