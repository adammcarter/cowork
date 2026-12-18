import CoworkToolKit

/// A tool whose call does not come back on its own: it waits until it is
/// cancelled, or an hour, whichever is first. It counts the calls it was given.
public actor MockHeldTool: ToolHandling {
  public private(set) var started = 0

  public init() {}

  public nonisolated var name: String {
    "held"
  }

  public nonisolated var schema: JSON {
    ["name": "held", "inputSchema": ["type": "object"]]
  }

  public func call(arguments _: JSON) async -> ToolResult {
    started += 1
    try? await Task.sleep(for: .seconds(3600))
    return ToolResult(fields: ["held": true])
  }
}
