import CoworkToolKit
import CoworkTools

public struct MockEchoTool: ToolHandling {
  public init() {}
  public var name: String {
    "echo"
  }

  public var schema: JSON {
    ["name": "echo", "inputSchema": ["type": "object"]]
  }

  public func call(arguments: JSON) -> ToolResult {
    ToolResult(fields: arguments)
  }
}
