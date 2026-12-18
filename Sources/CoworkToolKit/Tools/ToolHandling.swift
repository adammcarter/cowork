/// A tool owns its schema and behavior; the session knows neither its arguments nor its daemon asks.
public protocol ToolHandling: Sendable {
  var name: String { get }
  var schema: JSON { get }
  func call(arguments: JSON) async -> ToolResult
  /// The same call, made by a session that can tell the caller the call is
  /// still alive. Most tools never wait, so the default ignores `progress`.
  func call(
    arguments: JSON,
    progress: any ProgressReporting,
  ) async -> ToolResult
}

public extension ToolHandling {
  func call(
    arguments: JSON,
    progress _: any ProgressReporting,
  ) async -> ToolResult {
    await call(arguments: arguments)
  }
}
