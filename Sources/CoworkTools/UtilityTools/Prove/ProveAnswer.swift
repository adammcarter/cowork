import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

enum ProveAnswer {
  static func call(_ arguments: ReadArguments, context: WriteContext) async throws -> ToolResult {
    let backend = try WriteArguments.text(arguments, "backend")
    let result = try await context.ask { .backendProve(request: $0, backend: backend) }
    guard case let .backendProof(proof) = result else { return WriteResult.refusal(result) }
    var fields: [String: JSON] = [
      "backend": .string(proof.backend),
      "hands": .string(proof.proven ? "proven" : "not_proven"),
      "hands-basis": .string(proof.proven ? "written_file" : "dispatch"),
      "hands-attempts": .integer(Int64(proof.attempts.count)),
    ]
    for (index, attempt) in proof.attempts.enumerated() {
      fields["hands-attempt-\(index + 1)"] = .string(attempt.outcome + "(" + attempt.ending + ")")
    }
    return ToolResult(fields: .object(fields))
  }
}
