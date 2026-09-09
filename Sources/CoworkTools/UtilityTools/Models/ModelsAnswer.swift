import CoworkRecords
import CoworkWire

enum ModelsAnswer {
  static func call(_ arguments: ReadArguments, context: WriteContext) async throws -> ToolResult {
    let backend = try arguments.string("backend")
    return try await WriteResult
      .refusal(context.ask { .backendModels(request: $0, backend: backend) })
  }
}
