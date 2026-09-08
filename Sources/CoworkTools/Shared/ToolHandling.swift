/// A tool owns its schema and behavior; the session knows neither its arguments nor its daemon asks.
public protocol ToolHandling: Sendable {
  var name: String { get }
  var schema: JSON { get }
  func call(arguments: JSON) async -> ToolResult
}
