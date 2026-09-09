import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport
import Foundation

enum ModelsAnswer {
  static func call(_ arguments: ReadArguments, context: WriteContext) async throws -> ToolResult {
    let backend = try arguments.string("backend")
    let result = try await context.ask { .backendModels(request: $0, backend: backend) }
    guard case let .backendCatalogues(rows) = result else { return WriteResult.refusal(result) }
    // The existing exact-payload channel preserves identifiers beyond diagnostic excerpt limits.
    let payload = try String(decoding: JSONEncoder().encode(rows), as: UTF8.self)
    return ToolResult(
      fields: ["count": .integer(Int64(rows.count))],
      payloadKey: "catalogue",
      payload: payload,
    )
  }
}
