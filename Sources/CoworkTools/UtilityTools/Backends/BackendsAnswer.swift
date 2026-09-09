import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

enum BackendsAnswer {
  static func call(_ arguments: ReadArguments, context: WriteContext) async throws -> ToolResult {
    let backend = try arguments.string("backend")
    let result = try await context.ask { .backends(request: $0, backend: backend) }
    guard case let .backends(rows) = result else { return WriteResult.refusal(result) }
    return ToolResult(fields: ["backends": .array(rows.map { row in
      [
        "id": .string(row.id),
        "kind": .string(row.kind),
        "model": .string(row.model),
        "effort": .bool(row.effort),
        "tool_servers": .bool(row.toolServers),
        "model_listing": .bool(row.modelListing),
        "available": row.available.map(JSON.bool) ?? .null,
        "availability_evidence": row.availabilityEvidence.map(JSON.string) ?? .null,
        "declared_servers": .array((row.declaredServers ?? []).map(JSON.string)),
        "warnings": .array((row.warnings ?? []).map(JSON.string)),
      ]
    })])
  }
}
