import CoworkRecords
import CoworkWire

enum ProveAnswer {
  static func call(_ arguments: ReadArguments, context: WriteContext) async throws -> ToolResult {
    let backend = try WriteArguments.text(arguments, "backend")
    return try await WriteResult
      .refusal(context.ask { .backendProve(request: $0, backend: backend) })
  }
}
