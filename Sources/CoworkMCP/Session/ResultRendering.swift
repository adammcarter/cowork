import CoworkToolKit

package protocol ResultRendering: Sendable {
  /// Compose the session's own directives onto a tool's answer.
  ///
  /// It takes the RESULT rather than its rendered value: a composer that read
  /// the rendered structured content and rebuilt an answer from it rendered
  /// every string twice.
  func withDirectives(_ result: ToolResult, tool: String) async -> JSON
  func acknowledge(_ value: JSON) async
}
