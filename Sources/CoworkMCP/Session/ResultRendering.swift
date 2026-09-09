import CoworkToolKit

package protocol ResultRendering: Sendable {
  func withDirectives(_ value: JSON, tool: String) async -> JSON
  func acknowledge(_ value: JSON) async
}
